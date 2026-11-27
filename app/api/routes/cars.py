from datetime import UTC, date, datetime, timedelta
from uuid import UUID

from fastapi import APIRouter, Query
from sqlalchemy import func, select
from sqlalchemy.orm import joinedload, selectinload

from app.api.deps import DB
from app.core.errors import NotFoundError, ValidationError
from app.domain.enums import CarCategory
from app.models import Car, Location
from app.schemas.car import (
    BlockedPeriod,
    CarAvailabilityResponse,
    CarListResponse,
    CarResponse,
    LocationResponse,
)
from app.services.availability import blocked_periods, car_search_query
from app.services.bookings import validate_dates
from app.services.serializers import car_to_response

router = APIRouter(tags=["cars"])


@router.get("/locations", response_model=list[LocationResponse], summary="Rental locations")
def list_locations(db: DB) -> list[LocationResponse]:
    locations = db.scalars(select(Location).order_by(Location.city, Location.name)).all()
    return [LocationResponse.model_validate(location) for location in locations]


@router.get("/cars", response_model=CarListResponse, summary="Search available cars")
def list_cars(
    db: DB,
    location_id: UUID | None = None,
    category: CarCategory | None = None,
    seats_min: int | None = Query(default=None, ge=2, le=9),
    start_date: date | None = None,
    end_date: date | None = None,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=12, ge=1, le=50),
) -> CarListResponse:
    if (start_date is None) != (end_date is None):
        raise ValidationError("Provide both start_date and end_date, or neither")
    if start_date is not None and end_date is not None:
        validate_dates(start_date, end_date)

    stmt = car_search_query(
        location_id=location_id,
        category=category,
        seats_min=seats_min,
        start_date=start_date,
        end_date=end_date,
    )
    total = db.scalar(select(func.count()).select_from(stmt.order_by(None).subquery())) or 0
    cars = db.scalars(
        stmt.order_by(Car.daily_rate_cents, Car.make, Car.model)
        .offset((page - 1) * page_size)
        .limit(page_size)
    ).all()

    return CarListResponse(
        items=[car_to_response(car) for car in cars],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.get("/cars/{car_id}", response_model=CarResponse, summary="Car detail")
def get_car(car_id: UUID, db: DB) -> CarResponse:
    car = db.scalar(
        select(Car)
        .options(joinedload(Car.location), selectinload(Car.images))
        .where(Car.id == car_id)
    )
    if car is None:
        raise NotFoundError("Car not found")
    return car_to_response(car)


@router.get(
    "/cars/{car_id}/availability",
    response_model=CarAvailabilityResponse,
    summary="Blocked date ranges for a car",
)
def get_availability(
    car_id: UUID,
    db: DB,
    start_date: date | None = None,
    end_date: date | None = None,
) -> CarAvailabilityResponse:
    car = db.get(Car, car_id)
    if car is None:
        raise NotFoundError("Car not found")

    if (start_date is None) != (end_date is None):
        raise ValidationError("Provide both start_date and end_date, or neither")

    if start_date is None or end_date is None:
        start_date = datetime.now(UTC).date()
        end_date = start_date + timedelta(days=90)
    else:
        validate_dates(start_date, end_date)

    blocks = blocked_periods(db, car_id, start_date, end_date)
    return CarAvailabilityResponse(
        car_id=car_id,
        blocked=[
            BlockedPeriod(
                start_date=block.period.lower,
                end_date=block.period.upper,
                kind=block.kind,
            )
            for block in blocks
        ],
    )
