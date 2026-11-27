from datetime import date
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field

from app.domain.enums import BlockKind, CarCategory, CarStatus, FuelType, Transmission


class LocationResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    name: str
    city: str
    address: str
    timezone: str


class CarImageResponse(BaseModel):
    id: UUID
    s3_key: str
    alt_text: str | None
    sort_order: int
    url: str


class CarResponse(BaseModel):
    id: UUID
    make: str
    model: str
    year: int
    category: CarCategory
    transmission: Transmission
    fuel_type: FuelType
    seats: int
    daily_rate_cents: int
    status: CarStatus
    description: str | None
    location: LocationResponse
    images: list[CarImageResponse] = Field(default_factory=list)
    image_url: str | None = None


class CarListResponse(BaseModel):
    items: list[CarResponse]
    total: int
    page: int
    page_size: int


class BlockedPeriod(BaseModel):
    start_date: date
    end_date: date
    kind: BlockKind


class CarAvailabilityResponse(BaseModel):
    car_id: UUID
    blocked: list[BlockedPeriod]
