from uuid import UUID, uuid4

from fastapi import APIRouter, status

from app.api.deps import DB, CurrentUser
from app.core.config import settings
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.domain.enums import BookingStatus, DocumentStatus, HistoryAction
from app.models import BookingDocument
from app.schemas.booking import BookingDocumentResponse
from app.schemas.document import (
    DocumentConfirmResponse,
    DocumentDownloadResponse,
    DocumentPresignRequest,
    DocumentPresignResponse,
)
from app.services.bookings import add_history, get_booking
from app.services.files import safe_filename, validate_document_type
from app.services.storage import get_storage

router = APIRouter(prefix="/bookings", tags=["documents"])


@router.post(
    "/{booking_id}/documents/presign",
    response_model=DocumentPresignResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Get a presigned upload for a booking document",
)
def presign_document(
    booking_id: UUID, payload: DocumentPresignRequest, db: DB, user: CurrentUser
) -> DocumentPresignResponse:
    booking = get_booking(db, user, booking_id)
    if booking.status not in {
        BookingStatus.PENDING,
        BookingStatus.CONFIRMED,
        BookingStatus.ACTIVE,
    }:
        raise ConflictError("Documents cannot be added to this booking")

    validate_document_type(payload.content_type)
    if payload.size_bytes > settings.max_document_bytes:
        raise ValidationError(
            f"Documents are limited to {settings.max_document_bytes // (1024 * 1024)} MB"
        )

    document_id = uuid4()
    filename = safe_filename(payload.filename)
    key = f"bookings/{booking.id}/{document_id}/{filename}"

    presigned = get_storage().presign_post(
        settings.s3_docs_bucket,
        key,
        payload.content_type,
        settings.max_document_bytes,
    )

    db.add(
        BookingDocument(
            id=document_id,
            booking_id=booking.id,
            uploaded_by=user.id,
            doc_type=payload.doc_type,
            s3_key=key,
            filename=filename,
            content_type=payload.content_type,
            size_bytes=payload.size_bytes,
            status=DocumentStatus.PENDING,
        )
    )
    db.commit()

    return DocumentPresignResponse(
        document_id=document_id,
        upload_url=presigned["url"],
        fields=presigned["fields"],
        expires_in=settings.presign_expire_seconds,
        s3_key=key,
    )


@router.post(
    "/{booking_id}/documents/{document_id}/confirm",
    response_model=DocumentConfirmResponse,
    summary="Confirm that a document upload finished",
)
def confirm_document(
    booking_id: UUID, document_id: UUID, db: DB, user: CurrentUser
) -> DocumentConfirmResponse:
    booking = get_booking(db, user, booking_id)
    document = db.get(BookingDocument, document_id)
    if document is None or document.booking_id != booking.id:
        raise NotFoundError("Document not found")

    if document.status in {DocumentStatus.UPLOADED, DocumentStatus.VERIFIED}:
        return DocumentConfirmResponse.model_validate(document)
    if document.status == DocumentStatus.REJECTED:
        raise ConflictError("This document was rejected")

    storage = get_storage()
    head = storage.head_object(settings.s3_docs_bucket, document.s3_key)
    actual_size = int(head.get("ContentLength", 0))

    if actual_size <= 0 or actual_size > settings.max_document_bytes:
        storage.delete_object(settings.s3_docs_bucket, document.s3_key)
        document.status = DocumentStatus.REJECTED
        document.size_bytes = max(actual_size, 1)
        add_history(
            db,
            booking,
            user.id,
            HistoryAction.DOCUMENT_UPLOADED,
            note=f"Rejected {document.filename}: invalid size",
        )
        db.commit()
        raise ValidationError("The uploaded file has an invalid size")

    document.size_bytes = actual_size
    document.status = DocumentStatus.UPLOADED
    add_history(
        db,
        booking,
        user.id,
        HistoryAction.DOCUMENT_UPLOADED,
        note=f"Uploaded {document.filename}",
    )
    db.commit()
    return DocumentConfirmResponse.model_validate(document)


@router.get(
    "/{booking_id}/documents",
    response_model=list[BookingDocumentResponse],
    summary="List booking documents",
)
def list_documents(
    booking_id: UUID, db: DB, user: CurrentUser
) -> list[BookingDocumentResponse]:
    booking = get_booking(db, user, booking_id)
    return [
        BookingDocumentResponse.model_validate(document)
        for document in booking.documents
    ]


@router.get(
    "/{booking_id}/documents/{document_id}/download",
    response_model=DocumentDownloadResponse,
    summary="Get a short-lived download URL",
)
def download_document(
    booking_id: UUID, document_id: UUID, db: DB, user: CurrentUser
) -> DocumentDownloadResponse:
    booking = get_booking(db, user, booking_id)
    document = db.get(BookingDocument, document_id)
    if document is None or document.booking_id != booking.id:
        raise NotFoundError("Document not found")
    if document.status not in {DocumentStatus.UPLOADED, DocumentStatus.VERIFIED}:
        raise ConflictError("This document is not ready to download")

    url = get_storage().presign_get(
        settings.s3_docs_bucket,
        document.s3_key,
        download_name=document.filename,
    )
    return DocumentDownloadResponse(
        download_url=url, expires_in=settings.presign_expire_seconds
    )
