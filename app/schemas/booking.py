from datetime import date, datetime
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.domain.enums import BookingStatus, DocumentStatus, DocumentType, PaymentStatus
from app.schemas.car import CarResponse, LocationResponse


class BookingCreate(BaseModel):
    car_id: UUID
    pickup_location_id: UUID
    dropoff_location_id: UUID
    start_date: date
    end_date: date
    extras: dict[str, bool] = Field(default_factory=dict)

    @model_validator(mode="after")
    def dates_must_be_ordered(self):
        if self.end_date <= self.start_date:
            raise ValueError("end_date must be after start_date")
        return self


class BookingUpdate(BaseModel):
    start_date: date | None = None
    end_date: date | None = None
    extras: dict[str, bool] | None = None
    status: BookingStatus | None = None

    @model_validator(mode="after")
    def at_least_one_field(self):
        if not any(
            value is not None
            for value in (self.start_date, self.end_date, self.extras, self.status)
        ):
            raise ValueError("at least one field must be provided")
        if (self.start_date is None) != (self.end_date is None):
            raise ValueError("start_date and end_date must be updated together")
        if self.start_date and self.end_date and self.end_date <= self.start_date:
            raise ValueError("end_date must be after start_date")
        return self


class PaymentResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    amount_cents: int
    currency: str
    status: PaymentStatus
    provider: str
    provider_ref: str | None
    created_at: datetime


class BookingHistoryResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    actor_id: UUID | None
    action: str
    field: str | None
    old_value: str | None
    new_value: str | None
    note: str | None
    created_at: datetime


class BookingDocumentResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    doc_type: DocumentType
    filename: str
    content_type: str
    size_bytes: int
    status: DocumentStatus
    created_at: datetime


class BookingSummary(BaseModel):
    id: UUID
    reference: str
    status: BookingStatus
    customer_id: UUID
    car: CarResponse
    pickup_location: LocationResponse
    dropoff_location: LocationResponse
    start_date: date
    end_date: date
    total_cents: int
    currency: str
    expires_at: datetime | None
    created_at: datetime


class BookingDetail(BookingSummary):
    daily_rate_cents: int
    extras: dict[str, bool]
    extras_cents: int
    tax_cents: int
    payment: PaymentResponse | None = None
    documents: list[BookingDocumentResponse] = Field(default_factory=list)
    history: list[BookingHistoryResponse] = Field(default_factory=list)


class BookingListResponse(BaseModel):
    items: list[BookingSummary]
    total: int
    page: int
    page_size: int
