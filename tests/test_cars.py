from datetime import date, timedelta
from uuid import uuid4

from tests.helpers import booking_payload


def test_search_filters(client, catalog):
    response = client.get("/api/v1/cars")
    assert response.status_code == 200
    body = response.json()
    assert body["total"] == 3
    assert {item["model"] for item in body["items"]} == {"Corolla", "Outback", "Model 3"}

    suv = client.get("/api/v1/cars", params={"category": "suv"}).json()
    assert suv["total"] == 1
    assert suv["items"][0]["model"] == "Outback"

    la = client.get(
        "/api/v1/cars", params={"location_id": str(catalog["la"].id)}
    ).json()
    assert la["total"] == 1
    assert la["items"][0]["model"] == "Model 3"

    big = client.get("/api/v1/cars", params={"seats_min": 6}).json()
    assert big["total"] == 0


def test_search_removes_cars_with_overlapping_bookings(client, catalog, customer, dates):
    response = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    )
    assert response.status_code == 201, response.text

    start, end = dates
    available = client.get(
        "/api/v1/cars",
        params={"start_date": str(start), "end_date": str(end)},
    )
    assert available.status_code == 200
    assert available.json()["total"] == 2
    assert all(item["model"] != "Corolla" for item in available.json()["items"])

    # A non-overlapping window still includes the car. The booking ends on
    # `end`, and a pickup on that day is allowed.
    later = client.get(
        "/api/v1/cars",
        params={
            "start_date": str(end),
            "end_date": str(end + timedelta(days=2)),
        },
    )
    assert later.status_code == 200
    assert later.json()["total"] == 3


def test_car_detail_and_availability(client, catalog, customer, dates):
    car_id = catalog["car_id"]
    detail = client.get(f"/api/v1/cars/{car_id}")
    assert detail.status_code == 200
    assert detail.json()["location"]["city"] == "San Francisco"

    response = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    )
    assert response.status_code == 201

    start, end = dates
    availability = client.get(
        f"/api/v1/cars/{car_id}/availability",
        params={"start_date": str(start), "end_date": str(end)},
    )
    assert availability.status_code == 200
    blocked = availability.json()["blocked"]
    assert len(blocked) == 1
    assert blocked[0]["kind"] == "booking"
    assert blocked[0]["start_date"] == str(start)
    assert blocked[0]["end_date"] == str(end)

    missing = client.get(f"/api/v1/cars/{uuid4()}")
    assert missing.status_code == 404


def test_search_rejects_half_a_date_range(client):
    response = client.get(
        "/api/v1/cars", params={"start_date": str(date.today())}
    )
    assert response.status_code == 422


def test_locations_are_public(client, catalog):
    response = client.get("/api/v1/locations")
    assert response.status_code == 200
    assert {item["city"] for item in response.json()} == {
        "San Francisco",
        "Los Angeles",
    }
