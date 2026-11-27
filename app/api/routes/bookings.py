from uuid import UUID

from fastapi import APIRouter, Header, Query, Response, status

from app.api.deps import DB, CurrentUser
from app.domain.enums import BookingStatus
from app.schemas.booking import (
    BookingCreate,
    BookingDetail,
    BookingHistoryResponse,
    BookingListResponse,
    BookingUpdate,
)
from app.services.bookings import (
    cancel_booking,
    confirm_booking,
    create_booking,
    get_booking,
    list_bookings,
    update_booking,
)
from app.services.serializers import booking_to_detail, booking_to_summary

router = APIRouter(prefix="/bookings", tags=["bookings"])


@router.post(
    "",
    response_model=BookingDetail,
    status_code=status.HTTP_201_CREATED,
    summary="Create a booking hold",
)
def create(
    payload: BookingCreate,
    db: DB,
    user: CurrentUser,
    response: Response,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> BookingDetail:
    booking, created = create_booking(db, user, payload, idempotency_key)
    if not created:
        response.status_code = status.HTTP_200_OK
        response.headers["Idempotent-Replay"] = "true"
    return booking_to_detail(booking)


@router.get("", response_model=BookingListResponse, summary="List bookings")
def index(
    db: DB,
    user: CurrentUser,
    status_filter: BookingStatus | None = Query(default=None, alias="status"),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=50),
) -> BookingListResponse:
    bookings, total = list_bookings(
        db,
        user,
        status=status_filter,
        page=page,
        page_size=page_size,
    )
    return BookingListResponse(
        items=[booking_to_summary(booking) for booking in bookings],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.get("/{booking_id}", response_model=BookingDetail, summary="Booking detail")
def show(booking_id: UUID, db: DB, user: CurrentUser) -> BookingDetail:
    return booking_to_detail(get_booking(db, user, booking_id))


@router.patch("/{booking_id}", response_model=BookingDetail, summary="Update a booking")
def update(
    booking_id: UUID, payload: BookingUpdate, db: DB, user: CurrentUser
) -> BookingDetail:
    return booking_to_detail(update_booking(db, user, booking_id, payload))


@router.post(
    "/{booking_id}/confirm",
    response_model=BookingDetail,
    summary="Confirm a pending hold",
)
def confirm(booking_id: UUID, db: DB, user: CurrentUser) -> BookingDetail:
    return booking_to_detail(confirm_booking(db, user, booking_id))


@router.post(
    "/{booking_id}/cancel",
    response_model=BookingDetail,
    summary="Cancel a booking and release the dates",
)
def cancel(booking_id: UUID, db: DB, user: CurrentUser) -> BookingDetail:
    return booking_to_detail(cancel_booking(db, user, booking_id))


@router.get(
    "/{booking_id}/history",
    response_model=list[BookingHistoryResponse],
    summary="Booking audit trail",
)
def history(booking_id: UUID, db: DB, user: CurrentUser) -> list[BookingHistoryResponse]:
    booking = get_booking(db, user, booking_id)
    return [BookingHistoryResponse.model_validate(entry) for entry in booking.history]
