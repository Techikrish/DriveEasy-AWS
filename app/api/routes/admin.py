from uuid import UUID, uuid4

from fastapi import APIRouter, Query, status
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql.ranges import Range
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import joinedload, selectinload

from app.api.deps import DB, AdminUser, StaffUser
from app.core.config import settings
from app.core.errors import (
    ConflictError,
    NotFoundError,
    ValidationError,
)
from app.domain.enums import (
    BlockKind,
    CarStatus,
    DocumentStatus,
    HistoryAction,
)
from app.models import BookingDocument, Car, CarBlock, CarImage, Location
from app.schemas.admin import (
    CarCreate,
    CarImageConfirmRequest,
    CarImagePresignRequest,
    CarImagePresignResponse,
    CarUpdate,
    MaintenanceCreate,
)
from app.schemas.booking import BookingListResponse
from app.schemas.car import (
    BlockedPeriod,
    CarImageResponse,
    CarListResponse,
    CarResponse,
)
from app.schemas.document import DocumentConfirmResponse, DocumentVerifyRequest
from app.services.bookings import add_history, list_bookings, validate_dates
from app.services.db_errors import sqlstate
from app.services.files import safe_filename, validate_image_type
from app.services.serializers import booking_to_summary, car_to_response
from app.services.storage import get_storage

router = APIRouter(prefix="/admin", tags=["admin"])


@router.get("/cars", response_model=CarListResponse, summary="Fleet inventory")
def fleet(
    db: DB,
    staff: StaffUser,
    location_id: UUID | None = None,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=50, ge=1, le=100),
) -> CarListResponse:
    conditions = []
    if location_id is not None:
        conditions.append(Car.location_id == location_id)

    cars = db.scalars(
        select(Car)
        .options(joinedload(Car.location), selectinload(Car.images))
        .where(*conditions)
        .order_by(Car.make, Car.model, Car.year)
        .offset((page - 1) * page_size)
        .limit(page_size)
    ).all()
    total = db.scalar(select(func.count()).select_from(Car).where(*conditions)) or 0
    return CarListResponse(
        items=[car_to_response(car) for car in cars],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.post(
    "/cars",
    response_model=CarResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Add a car",
)
def create_car(payload: CarCreate, db: DB, admin: AdminUser) -> CarResponse:
    if db.get(Location, payload.location_id) is None:
        raise NotFoundError("Location not found")

    car = Car(**payload.model_dump(), status=CarStatus.AVAILABLE)
    db.add(car)
    db.commit()
    db.refresh(car)
    return car_to_response(car)


@router.patch("/cars/{car_id}", response_model=CarResponse, summary="Update a car")
def update_car(
    car_id: UUID, payload: CarUpdate, db: DB, admin: AdminUser
) -> CarResponse:
    car = db.get(Car, car_id)
    if car is None:
        raise NotFoundError("Car not found")

    for field, value in payload.model_dump(exclude_unset=True).items():
        setattr(car, field, value)
    db.commit()
    db.refresh(car)
    return car_to_response(car)


@router.post(
    "/cars/{car_id}/maintenance",
    response_model=BlockedPeriod,
    status_code=status.HTTP_201_CREATED,
    summary="Block a car for maintenance",
)
def add_maintenance(
    car_id: UUID, payload: MaintenanceCreate, db: DB, admin: AdminUser
) -> BlockedPeriod:
    validate_dates(payload.start_date, payload.end_date)
    car = db.get(Car, car_id)
    if car is None:
        raise NotFoundError("Car not found")

    block = CarBlock(
        car_id=car.id,
        period=Range(payload.start_date, payload.end_date, bounds="[)"),
        kind=BlockKind.MAINTENANCE,
    )
    try:
        db.add(block)
        db.flush()
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        if sqlstate(exc) == "23P01":
            raise ConflictError(
                "The car already has a booking or maintenance block in that window"
            ) from exc
        raise

    return BlockedPeriod(
        start_date=payload.start_date,
        end_date=payload.end_date,
        kind=BlockKind.MAINTENANCE,
    )


@router.post(
    "/cars/{car_id}/images/presign",
    response_model=CarImagePresignResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Get a presigned upload for a car photo",
)
def presign_car_image(
    car_id: UUID, payload: CarImagePresignRequest, db: DB, admin: AdminUser
) -> CarImagePresignResponse:
    car = db.get(Car, car_id)
    if car is None:
        raise NotFoundError("Car not found")
    validate_image_type(payload.content_type)
    if payload.size_bytes > settings.max_image_bytes:
        raise ValidationError(
            f"Images are limited to {settings.max_image_bytes // (1024 * 1024)} MB"
        )

    filename = safe_filename(payload.filename)
    key = f"cars/{car.id}/{uuid4().hex}/{filename}"
    presigned = get_storage().presign_post(
        settings.s3_media_bucket,
        key,
        payload.content_type,
        settings.max_image_bytes,
    )
    return CarImagePresignResponse(
        upload_url=presigned["url"],
        fields=presigned["fields"],
        expires_in=settings.presign_expire_seconds,
        s3_key=key,
    )


@router.post(
    "/cars/{car_id}/images/confirm",
    response_model=CarImageResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Attach an uploaded photo to a car",
)
def confirm_car_image(
    car_id: UUID,
    payload: CarImageConfirmRequest,
    db: DB,
    admin: AdminUser,
) -> CarImageResponse:
    car = db.get(Car, car_id)
    if car is None:
        raise NotFoundError("Car not found")
    if not payload.s3_key.startswith(f"cars/{car.id}/"):
        raise ValidationError("That image does not belong to this car")

    head = get_storage().head_object(settings.s3_media_bucket, payload.s3_key)
    size = int(head.get("ContentLength", 0))
    if size <= 0:
        raise ValidationError("The uploaded image is empty")
    if size > settings.max_image_bytes:
        raise ValidationError("The uploaded image is too large")

    image = CarImage(
        car_id=car.id,
        s3_key=payload.s3_key,
        alt_text=payload.alt_text,
        sort_order=payload.sort_order,
    )
    try:
        db.add(image)
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise ConflictError("That image is already attached to a car") from exc

    db.refresh(image)
    return CarImageResponse(
        id=image.id,
        s3_key=image.s3_key,
        alt_text=image.alt_text,
        sort_order=image.sort_order,
        url=get_storage().object_url(image.s3_key),
    )


@router.get(
    "/bookings",
    response_model=BookingListResponse,
    summary="All bookings (staff view)",
)
def all_bookings(
    db: DB,
    staff: StaffUser,
    customer_id: UUID | None = None,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=50, ge=1, le=100),
) -> BookingListResponse:
    bookings, total = list_bookings(
        db,
        staff,
        customer_id=customer_id,
        page=page,
        page_size=page_size,
    )
    return BookingListResponse(
        items=[booking_to_summary(booking) for booking in bookings],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.patch(
    "/documents/{document_id}/verify",
    response_model=DocumentConfirmResponse,
    summary="Verify or reject a document",
)
def verify_document(
    document_id: UUID,
    payload: DocumentVerifyRequest,
    db: DB,
    staff: StaffUser,
) -> DocumentConfirmResponse:
    if payload.status not in {DocumentStatus.VERIFIED, DocumentStatus.REJECTED}:
        raise ValidationError("Status must be verified or rejected")

    document = db.get(BookingDocument, document_id)
    if document is None:
        raise NotFoundError("Document not found")
    if document.status == DocumentStatus.PENDING:
        raise ConflictError("The file has not been uploaded yet")

    document.status = payload.status
    add_history(
        db,
        document.booking,
        staff.id,
        HistoryAction.DOCUMENT_VERIFIED,
        note=payload.note or f"Document {payload.status.value}",
    )
    db.commit()
    return DocumentConfirmResponse.model_validate(document)
