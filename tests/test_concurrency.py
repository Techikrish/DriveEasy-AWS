import asyncio
from collections import Counter

import httpx
from sqlalchemy import func, select

from app.main import app
from app.models import Booking, CarBlock
from tests.helpers import booking_payload


async def _post_many(url: str, payload: dict, headers: dict, count: int):
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(
        transport=transport, base_url="http://testserver", timeout=30
    ) as client:
        return await asyncio.gather(
            *[
                client.post(url, json=payload, headers=headers)
                for _ in range(count)
            ]
        )


async def test_fifty_concurrent_bookings_create_exactly_one(
    client, catalog, customer, dates, db
):
    payload = booking_payload(catalog, dates)
    responses = await _post_many(
        "/api/v1/bookings", payload, customer["headers"], 50
    )

    statuses = Counter(response.status_code for response in responses)
    assert statuses[201] == 1, statuses
    assert statuses[409] == 49, statuses

    for response in responses:
        if response.status_code == 409:
            assert response.json()["error"]["code"] == "car_unavailable"

    db.expire_all()
    assert db.scalar(select(func.count()).select_from(Booking)) == 1
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 1


async def test_concurrent_idempotent_retries_return_one_booking(
    client, catalog, customer, dates, db
):
    payload = booking_payload(catalog, dates)
    headers = {**customer["headers"], "Idempotency-Key": "one-click-checkout"}
    responses = await _post_many("/api/v1/bookings", payload, headers, 20)

    statuses = Counter(response.status_code for response in responses)
    assert statuses[201] == 1, statuses
    assert statuses[200] == 19, statuses

    ids = {response.json()["id"] for response in responses}
    assert len(ids) == 1

    db.expire_all()
    assert db.scalar(select(func.count()).select_from(Booking)) == 1
