from datetime import date
from uuid import UUID

from pydantic import BaseModel, Field, field_validator

from app.domain.enums import CarCategory, CarStatus, FuelType, Transmission


class CarCreate(BaseModel):
    location_id: UUID
    make: str = Field(min_length=1, max_length=60)
    model: str = Field(min_length=1, max_length=60)
    year: int = Field(ge=1990, le=2100)
    category: CarCategory
    transmission: Transmission
    fuel_type: FuelType
    seats: int = Field(ge=2, le=9)
    daily_rate_cents: int = Field(gt=0)
    description: str | None = Field(default=None, max_length=2000)

    @field_validator("make", "model")
    @classmethod
    def strip_text(cls, value: str) -> str:
        return value.strip()


class CarUpdate(BaseModel):
    make: str | None = Field(default=None, min_length=1, max_length=60)
    model: str | None = Field(default=None, min_length=1, max_length=60)
    year: int | None = Field(default=None, ge=1990, le=2100)
    category: CarCategory | None = None
    transmission: Transmission | None = None
    fuel_type: FuelType | None = None
    seats: int | None = Field(default=None, ge=2, le=9)
    daily_rate_cents: int | None = Field(default=None, gt=0)
    status: CarStatus | None = None
    description: str | None = Field(default=None, max_length=2000)


class MaintenanceCreate(BaseModel):
    start_date: date
    end_date: date
    reason: str | None = Field(default=None, max_length=500)


class CarImagePresignRequest(BaseModel):
    filename: str = Field(min_length=1, max_length=255)
    content_type: str = Field(min_length=3, max_length=120)
    size_bytes: int = Field(gt=0)


class CarImagePresignResponse(BaseModel):
    upload_url: str
    fields: dict[str, str]
    expires_in: int
    s3_key: str


class CarImageConfirmRequest(BaseModel):
    s3_key: str = Field(min_length=1, max_length=512)
    alt_text: str | None = Field(default=None, max_length=200)
    sort_order: int = Field(default=0, ge=0, le=100)
