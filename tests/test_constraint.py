from datetime import date, timedelta

import pytest
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql.ranges import Range
from sqlalchemy.exc import IntegrityError

from app.domain.enums import BlockKind
from app.models import CarBlock
from app.services.db_errors import sqlstate


def _block(car_id, start: date, end: date) -> CarBlock:
    return CarBlock(
        car_id=car_id,
        period=Range(start, end, bounds="[)"),
        kind=BlockKind.MAINTENANCE,
    )


def test_postgres_rejects_overlapping_blocks(catalog, db):
    start = date.today() + timedelta(days=60)
    db.add(_block(catalog["car_id"], start, start + timedelta(days=3)))
    db.commit()

    db.add(_block(catalog["car_id"], start + timedelta(days=1), start + timedelta(days=4)))
    with pytest.raises(IntegrityError) as excinfo:
        db.commit()

    assert sqlstate(excinfo.value) == "23P01"
    db.rollback()
    db.expire_all()
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 1


def test_adjacent_blocks_are_allowed(catalog, db):
    start = date.today() + timedelta(days=60)
    db.add(_block(catalog["car_id"], start, start + timedelta(days=3)))
    db.add(_block(catalog["car_id"], start + timedelta(days=3), start + timedelta(days=6)))
    db.commit()
    db.expire_all()
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 2


def test_different_cars_can_overlap(catalog, db):
    start = date.today() + timedelta(days=60)
    db.add(_block(catalog["car_id"], start, start + timedelta(days=3)))
    db.add(_block(catalog["suv"].id, start, start + timedelta(days=3)))
    db.commit()
    db.expire_all()
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 2
