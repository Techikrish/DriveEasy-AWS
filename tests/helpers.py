from __future__ import annotations


def booking_payload(
    catalog: dict,
    dates: tuple,
    *,
    car_key: str = "economy",
    extras: dict | None = None,
    **overrides,
) -> dict:
    car = catalog[car_key]
    start, end = dates
    payload = {
        "car_id": str(car.id),
        "pickup_location_id": str(car.location_id),
        "dropoff_location_id": str(car.location_id),
        "start_date": str(start),
        "end_date": str(end),
        "extras": extras or {},
    }
    payload.update(overrides)
    return payload
