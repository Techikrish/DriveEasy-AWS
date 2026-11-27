import httpx

from tests.helpers import booking_payload

PDF_BYTES = b"%PDF-1.4\nDriveEasy test document\n"


def _create_booking(client, catalog, customer, dates) -> dict:
    response = client.post(
        "/api/v1/bookings",
        json=booking_payload(catalog, dates),
        headers=customer["headers"],
    )
    assert response.status_code == 201, response.text
    return response.json()


def _presign(client, booking_id, customer, **overrides) -> dict:
    payload = {
        "doc_type": "driver_license",
        "filename": "license.pdf",
        "content_type": "application/pdf",
        "size_bytes": len(PDF_BYTES),
    }
    payload.update(overrides)
    response = client.post(
        f"/api/v1/bookings/{booking_id}/documents/presign",
        json=payload,
        headers=customer["headers"],
    )
    return response


def _upload(presigned: dict, content: bytes = PDF_BYTES) -> httpx.Response:
    return httpx.post(
        presigned["upload_url"],
        data=presigned["fields"],
        files={"file": ("license.pdf", content, "application/pdf")},
        timeout=20,
    )


def test_document_upload_confirm_download_and_verify(
    client, catalog, customer, staff, dates
):
    booking = _create_booking(client, catalog, customer, dates)

    presign = _presign(client, booking["id"], customer)
    assert presign.status_code == 201, presign.text
    presigned = presign.json()
    assert presigned["s3_key"].startswith(f"bookings/{booking['id']}/")

    uploaded = _upload(presigned)
    assert uploaded.status_code in {200, 204}, uploaded.text

    confirm = client.post(
        f"/api/v1/bookings/{booking['id']}/documents/{presigned['document_id']}/confirm",
        headers=customer["headers"],
    )
    assert confirm.status_code == 200, confirm.text
    document = confirm.json()
    assert document["status"] == "uploaded"
    assert document["size_bytes"] == len(PDF_BYTES)

    listing = client.get(
        f"/api/v1/bookings/{booking['id']}/documents", headers=customer["headers"]
    )
    assert listing.status_code == 200
    assert len(listing.json()) == 1

    download = client.get(
        f"/api/v1/bookings/{booking['id']}/documents/{document['id']}/download",
        headers=customer["headers"],
    )
    assert download.status_code == 200
    fetched = httpx.get(download.json()["download_url"], timeout=20)
    assert fetched.status_code == 200
    assert fetched.content == PDF_BYTES

    verify = client.patch(
        f"/api/v1/admin/documents/{document['id']}/verify",
        json={"status": "verified", "note": "Looks good"},
        headers=staff["headers"],
    )
    assert verify.status_code == 200, verify.text
    assert verify.json()["status"] == "verified"

    history = client.get(
        f"/api/v1/bookings/{booking['id']}/history", headers=customer["headers"]
    ).json()
    assert [entry["action"] for entry in history] == [
        "created",
        "document_uploaded",
        "document_verified",
    ]


def test_document_type_and_size_are_validated(client, catalog, customer, dates):
    booking = _create_booking(client, catalog, customer, dates)

    bad_type = _presign(client, booking["id"], customer, content_type="text/html")
    assert bad_type.status_code == 422

    too_big = _presign(client, booking["id"], customer, size_bytes=11 * 1024 * 1024)
    assert too_big.status_code == 422


def test_confirm_without_upload_is_a_404(client, catalog, customer, dates):
    booking = _create_booking(client, catalog, customer, dates)
    presigned = _presign(client, booking["id"], customer).json()

    response = client.post(
        f"/api/v1/bookings/{booking['id']}/documents/{presigned['document_id']}/confirm",
        headers=customer["headers"],
    )
    assert response.status_code == 404


def test_another_customer_cannot_touch_a_document(
    client, catalog, customer, second_customer, dates
):
    booking = _create_booking(client, catalog, customer, dates)
    presigned = _presign(client, booking["id"], customer).json()

    response = client.get(
        f"/api/v1/bookings/{booking['id']}/documents", headers=second_customer["headers"]
    )
    assert response.status_code == 404

    response = client.post(
        f"/api/v1/bookings/{booking['id']}/documents/{presigned['document_id']}/confirm",
        headers=second_customer["headers"],
    )
    assert response.status_code == 404


def test_customers_cannot_verify_documents(client, catalog, customer, dates):
    booking = _create_booking(client, catalog, customer, dates)
    presigned = _presign(client, booking["id"], customer).json()
    _upload(presigned)
    client.post(
        f"/api/v1/bookings/{booking['id']}/documents/{presigned['document_id']}/confirm",
        headers=customer["headers"],
    )

    response = client.patch(
        f"/api/v1/admin/documents/{presigned['document_id']}/verify",
        json={"status": "verified"},
        headers=customer["headers"],
    )
    assert response.status_code == 403
