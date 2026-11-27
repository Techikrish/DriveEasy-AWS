from datetime import timedelta

import httpx

from tests.helpers import booking_payload

PNG_BYTES = b"\x89PNG\r\n\x1a\n" + b"driveeasy" * 20


def test_admin_can_manage_the_fleet(client, catalog, admin, staff, customer):
    payload = {
        "location_id": str(catalog["sf"].id),
        "make": "Hyundai",
        "model": "Ioniq 5",
        "year": 2024,
        "category": "suv",
        "transmission": "automatic",
        "fuel_type": "electric",
        "seats": 5,
        "daily_rate_cents": 9500,
        "description": "A new EV in the fleet.",
    }
    response = client.post(
        "/api/v1/admin/cars", json=payload, headers=admin["headers"]
    )
    assert response.status_code == 201, response.text
    car = response.json()
    assert car["make"] == "Hyundai"
    assert car["status"] == "available"

    update = client.patch(
        f"/api/v1/admin/cars/{car['id']}",
        json={"daily_rate_cents": 8900, "status": "retired"},
        headers=admin["headers"],
    )
    assert update.status_code == 200
    assert update.json()["daily_rate_cents"] == 8900
    assert update.json()["status"] == "retired"

    fleet = client.get("/api/v1/admin/cars", headers=staff["headers"])
    assert fleet.status_code == 200
    assert fleet.json()["total"] == 4
    assert any(item["status"] == "retired" for item in fleet.json()["items"])

    forbidden = client.post(
        "/api/v1/admin/cars", json=payload, headers=staff["headers"]
    )
    assert forbidden.status_code == 403

    forbidden = client.post(
        "/api/v1/admin/cars", json=payload, headers=customer["headers"]
    )
    assert forbidden.status_code == 403


def test_admin_create_car_requires_a_location(client, admin):
    payload = {
        "location_id": "00000000-0000-0000-0000-000000000000",
        "make": "Hyundai",
        "model": "Ioniq 5",
        "year": 2024,
        "category": "suv",
        "transmission": "automatic",
        "fuel_type": "electric",
        "seats": 5,
        "daily_rate_cents": 9500,
    }
    response = client.post(
        "/api/v1/admin/cars", json=payload, headers=admin["headers"]
    )
    assert response.status_code == 404


def test_maintenance_blocks_dates_and_rejects_overlaps(
    client, catalog, admin, customer, dates
):
    start, end = dates
    booking = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    )
    assert booking.status_code == 201

    overlap = client.post(
        f"/api/v1/admin/cars/{catalog['car_id']}/maintenance",
        json={"start_date": str(start), "end_date": str(end), "reason": "Service"},
        headers=admin["headers"],
    )
    assert overlap.status_code == 409
    assert overlap.json()["error"]["code"] == "conflict"

    later_start = start + timedelta(days=40)
    later_end = later_start + timedelta(days=2)
    maintenance = client.post(
        f"/api/v1/admin/cars/{catalog['car_id']}/maintenance",
        json={
            "start_date": str(later_start),
            "end_date": str(later_end),
            "reason": "Oil change",
        },
        headers=admin["headers"],
    )
    assert maintenance.status_code == 201, maintenance.text
    assert maintenance.json()["kind"] == "maintenance"

    availability = client.get(
        f"/api/v1/cars/{catalog['car_id']}/availability",
        params={"start_date": str(later_start), "end_date": str(later_end)},
    ).json()
    assert [block["kind"] for block in availability["blocked"]] == ["maintenance"]

    search = client.get(
        "/api/v1/cars",
        params={"start_date": str(later_start), "end_date": str(later_end)},
    ).json()
    assert search["total"] == 2


def test_staff_can_list_all_bookings_but_customers_cannot(
    client, catalog, customer, staff, dates
):
    client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    )

    response = client.get("/api/v1/admin/bookings", headers=staff["headers"])
    assert response.status_code == 200
    assert response.json()["total"] == 1

    response = client.get("/api/v1/admin/bookings", headers=customer["headers"])
    assert response.status_code == 403


def test_admin_can_upload_a_car_image(client, catalog, admin):
    presign = client.post(
        f"/api/v1/admin/cars/{catalog['car_id']}/images/presign",
        json={
            "filename": "corolla.png",
            "content_type": "image/png",
            "size_bytes": len(PNG_BYTES),
        },
        headers=admin["headers"],
    )
    assert presign.status_code == 201, presign.text
    presigned = presign.json()

    uploaded = httpx.post(
        presigned["upload_url"],
        data=presigned["fields"],
        files={"file": ("corolla.png", PNG_BYTES, "image/png")},
        timeout=20,
    )
    assert uploaded.status_code in {200, 204}

    confirm = client.post(
        f"/api/v1/admin/cars/{catalog['car_id']}/images/confirm",
        json={
            "s3_key": presigned["s3_key"],
            "alt_text": "A white Toyota Corolla",
            "sort_order": 0,
        },
        headers=admin["headers"],
    )
    assert confirm.status_code == 201, confirm.text
    assert confirm.json()["url"]

    detail = client.get(f"/api/v1/cars/{catalog['car_id']}").json()
    assert len(detail["images"]) == 1
    assert detail["image_url"]

    wrong_key = client.post(
        f"/api/v1/admin/cars/{catalog['car_id']}/images/confirm",
        json={"s3_key": f"cars/{catalog['suv'].id}/nope.png"},
        headers=admin["headers"],
    )
    assert wrong_key.status_code == 422
