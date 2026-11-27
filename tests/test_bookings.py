from datetime import UTC, datetime, timedelta

from sqlalchemy import func, select, update

from app.domain.enums import BookingStatus, PaymentStatus
from app.models import Booking, CarBlock
from app.services.bookings import expire_pending_bookings
from tests.helpers import booking_payload


def test_create_booking_hold(client, catalog, customer, dates, db):
    response = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates, extras={"gps": True}),
        headers=customer["headers"],
    )
    assert response.status_code == 201, response.text
    body = response.json()

    assert body["status"] == "pending"
    assert body["reference"].startswith("DE-")
    assert body["expires_at"] is not None
    assert body["payment"]["status"] == "authorized"
    assert body["total_cents"] == 5000 * 3 + 1500 + 1650
    assert [entry["action"] for entry in body["history"]] == ["created"]

    db.expire_all()
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 1


def test_idempotency_key_replays_the_same_booking(client, catalog, customer, dates, db):
    payload = booking_payload(catalog, dates)
    headers = {**customer["headers"], "Idempotency-Key": "checkout-attempt-1"}

    first = client.post("/api/v1/bookings", json=payload, headers=headers)
    assert first.status_code == 201

    second = client.post("/api/v1/bookings", json=payload, headers=headers)
    assert second.status_code == 200
    assert second.headers["Idempotent-Replay"] == "true"
    assert second.json()["id"] == first.json()["id"]

    db.expire_all()
    assert db.scalar(select(func.count()).select_from(Booking)) == 1


def test_a_second_booking_for_the_same_dates_is_rejected(
    client, catalog, customer, second_customer, dates
):
    payload = booking_payload(catalog, dates)
    first = client.post(
        "/api/v1/bookings", json=payload, headers=customer["headers"]
    )
    assert first.status_code == 201

    second = client.post(
        "/api/v1/bookings", json=payload, headers=second_customer["headers"]
    )
    assert second.status_code == 409
    assert second.json()["error"]["code"] == "car_unavailable"


def test_confirm_captures_payment(client, catalog, customer, dates):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()

    response = client.post(
        f"/api/v1/bookings/{created['id']}/confirm", headers=customer["headers"]
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["status"] == "confirmed"
    assert body["expires_at"] is None
    assert body["payment"]["status"] == "captured"
    assert [entry["action"] for entry in body["history"]] == ["created", "confirmed"]

    # Confirming twice is safe.
    again = client.post(
        f"/api/v1/bookings/{created['id']}/confirm", headers=customer["headers"]
    )
    assert again.status_code == 200
    assert again.json()["status"] == "confirmed"


def test_cancel_releases_the_dates(client, catalog, customer, dates, db):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()
    client.post(f"/api/v1/bookings/{created['id']}/confirm", headers=customer["headers"])

    response = client.post(
        f"/api/v1/bookings/{created['id']}/cancel", headers=customer["headers"]
    )
    assert response.status_code == 200
    assert response.json()["status"] == "cancelled"
    assert response.json()["payment"]["status"] == "refunded"

    start, end = dates
    availability = client.get(
        f"/api/v1/cars/{catalog['car_id']}/availability",
        params={"start_date": str(start), "end_date": str(end)},
    ).json()
    assert availability["blocked"] == []

    db.expire_all()
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 0

    # Cancelling twice is idempotent.
    again = client.post(
        f"/api/v1/bookings/{created['id']}/cancel", headers=customer["headers"]
    )
    assert again.status_code == 200
    assert again.json()["status"] == "cancelled"


def test_date_change_that_overlaps_another_booking_fails(
    client, catalog, customer, dates
):
    start, end = dates
    first = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, (start, end)),
        headers=customer["headers"],
    ).json()

    other_dates = (start + timedelta(days=20), start + timedelta(days=23))
    client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, other_dates),
        headers=customer["headers"],
    )

    response = client.patch(
        f"/api/v1/bookings/{first['id']}",
        json={
            "start_date": str(other_dates[0]),
            "end_date": str(other_dates[1]),
        },
        headers=customer["headers"],
    )
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "car_unavailable"

    # The failed change was rolled back; the original dates still hold.
    detail = client.get(
        f"/api/v1/bookings/{first['id']}", headers=customer["headers"]
    ).json()
    assert detail["start_date"] == str(start)
    assert detail["end_date"] == str(end)


def test_update_dates_and_extras_reprices(client, catalog, customer, dates):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()

    start, _ = dates
    new_start = start + timedelta(days=40)
    new_end = new_start + timedelta(days=2)
    response = client.patch(
        f"/api/v1/bookings/{created['id']}",
        json={
            "start_date": str(new_start),
            "end_date": str(new_end),
            "extras": {"child_seat": True},
        },
        headers=customer["headers"],
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["start_date"] == str(new_start)
    assert body["end_date"] == str(new_end)
    assert body["extras"] == {"child_seat": True}
    assert body["extras_cents"] == 2 * 800
    assert body["total_cents"] == 2 * 5000 + 1600 + 1160


def test_customers_cannot_read_or_change_other_bookings(
    client, catalog, customer, second_customer, dates
):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()

    response = client.get(
        f"/api/v1/bookings/{created['id']}", headers=second_customer["headers"]
    )
    assert response.status_code == 404

    response = client.post(
        f"/api/v1/bookings/{created['id']}/cancel",
        headers=second_customer["headers"],
    )
    assert response.status_code == 404


def test_staff_see_all_bookings_and_can_transition_status(
    client, catalog, customer, staff, dates
):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()

    listing = client.get("/api/v1/bookings", headers=staff["headers"])
    assert listing.status_code == 200
    assert listing.json()["total"] == 1

    confirmed = client.patch(
        f"/api/v1/bookings/{created['id']}",
        json={"status": "confirmed"},
        headers=staff["headers"],
    )
    assert confirmed.status_code == 200
    assert confirmed.json()["status"] == "confirmed"
    assert confirmed.json()["payment"]["status"] == "captured"

    active = client.patch(
        f"/api/v1/bookings/{created['id']}",
        json={"status": "active"},
        headers=staff["headers"],
    )
    assert active.status_code == 200

    completed = client.patch(
        f"/api/v1/bookings/{created['id']}",
        json={"status": "completed"},
        headers=staff["headers"],
    )
    assert completed.status_code == 200
    assert completed.json()["status"] == "completed"

    cannot_cancel = client.post(
        f"/api/v1/bookings/{created['id']}/cancel", headers=staff["headers"]
    )
    assert cannot_cancel.status_code == 409


def test_customers_cannot_set_status(client, catalog, customer, dates):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()

    response = client.patch(
        f"/api/v1/bookings/{created['id']}",
        json={"status": "confirmed"},
        headers=customer["headers"],
    )
    assert response.status_code == 403


def test_invalid_dates_are_rejected(client, catalog, customer, dates):
    start, _ = dates
    payload = booking_payload(
        catalog,
        (datetime.now(UTC).date() - timedelta(days=2), start + timedelta(days=3)),
    )
    response = client.post(
        "/api/v1/bookings", json=payload, headers=customer["headers"]
    )
    assert response.status_code == 422

    too_long = booking_payload(
        catalog,
        (start, start + timedelta(days=31)),
    )
    response = client.post(
        "/api/v1/bookings", json=too_long, headers=customer["headers"]
    )
    assert response.status_code == 422

    backwards = booking_payload(catalog, (start, start))
    response = client.post(
        "/api/v1/bookings", json=backwards, headers=customer["headers"]
    )
    assert response.status_code == 422


def test_expired_hold_releases_the_car(client, catalog, customer, dates, db):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()

    db.execute(
        update(Booking)
        .where(Booking.id == created["id"])
        .values(expires_at=datetime.now(UTC) - timedelta(minutes=1))
    )
    db.commit()
    db.expire_all()

    assert expire_pending_bookings(db) == 1
    db.expire_all()

    booking = db.get(Booking, created["id"])
    assert booking.status == BookingStatus.EXPIRED
    assert booking.payment.status == PaymentStatus.FAILED
    assert db.scalar(select(func.count()).select_from(CarBlock)) == 0

    start, end = dates
    availability = client.get(
        f"/api/v1/cars/{catalog['car_id']}/availability",
        params={"start_date": str(start), "end_date": str(end)},
    ).json()
    assert availability["blocked"] == []

    confirm = client.post(
        f"/api/v1/bookings/{created['id']}/confirm", headers=customer["headers"]
    )
    assert confirm.status_code == 409

    assert expire_pending_bookings(db) == 0


def test_booking_history_is_an_audit_trail(client, catalog, customer, dates):
    created = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    ).json()
    client.post(f"/api/v1/bookings/{created['id']}/confirm", headers=customer["headers"])
    client.post(f"/api/v1/bookings/{created['id']}/cancel", headers=customer["headers"])

    response = client.get(
        f"/api/v1/bookings/{created['id']}/history", headers=customer["headers"]
    )
    assert response.status_code == 200
    actions = [entry["action"] for entry in response.json()]
    assert actions == ["created", "confirmed", "cancelled"]
