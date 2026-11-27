from datetime import date
from uuid import UUID

from sqlalchemy import Select, and_, exists, func, select
from sqlalchemy.orm import Session, joinedload, selectinload

from app.domain.enums import CarCategory, CarStatus
from app.models import Car, CarBlock


def overlap_clause(car_id: UUID, start_date: date, end_date: date):
    """Postgres daterange overlap: [start, end) && [block_start, block_end)."""
    return and_(
        CarBlock.car_id == car_id,
        CarBlock.period.op("&&")(func.daterange(start_date, end_date, "[)")),
    )


def is_car_available(db: Session, car_id: UUID, start_date: date, end_date: date) -> bool:
    stmt = select(CarBlock.id).where(overlap_clause(car_id, start_date, end_date)).limit(1)
    return db.scalar(stmt) is None


def blocked_periods(
    db: Session, car_id: UUID, start_date: date, end_date: date
) -> list[CarBlock]:
    stmt = (
        select(CarBlock)
        .where(overlap_clause(car_id, start_date, end_date))
        .order_by(CarBlock.period)
    )
    return list(db.scalars(stmt).all())


def car_search_query(
    *,
    location_id: UUID | None,
    category: CarCategory | None,
    seats_min: int | None,
    start_date: date | None,
    end_date: date | None,
) -> Select:
    stmt = (
        select(Car)
        .where(Car.status == CarStatus.AVAILABLE)
        .options(joinedload(Car.location), selectinload(Car.images))
    )
    if location_id:
        stmt = stmt.where(Car.location_id == location_id)
    if category:
        stmt = stmt.where(Car.category == category)
    if seats_min:
        stmt = stmt.where(Car.seats >= seats_min)
    if start_date and end_date:
        blocked = exists(
            select(CarBlock.id).where(
                CarBlock.car_id == Car.id,
                CarBlock.period.op("&&")(func.daterange(start_date, end_date, "[)")),
            )
        )
        stmt = stmt.where(~blocked)
    return stmt
