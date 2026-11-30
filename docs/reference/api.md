# API reference

Base path: `/api/v1`. All request and response bodies are JSON unless noted. UUIDs are canonical strings.

Interactive docs are served by FastAPI at `/docs` (Swagger UI) and `/redoc`.

---

## Authentication

```http
Authorization: Bearer <jwt>
```

Get a token from `POST /auth/login`. Tokens expire after 60 minutes. The role is embedded in the token and re-checked against the user row on every request.

| Role | Can |
|---|---|
| `customer` | Manage their own bookings and documents |
| `staff` | Read all bookings, verify documents, advance statuses |
| `admin` | Everything staff can do, plus fleet and maintenance |

---

## Error shape

Every application error returns the same envelope:

```json
{
  "error": {
    "code": "car_unavailable",
    "message": "Those dates are no longer available for this car",
    "request_id": "2e6f5f0c-6b1e-4a6f-8a4d-3f6a1c9b0e77",
    "details": null
  }
}
```

| HTTP | `code` | Meaning |
|---|---|---|
| 400 | `bad_request` | Malformed request the app could not map |
| 401 | `unauthorized` | Missing, invalid, or expired token |
| 403 | `forbidden` | Authenticated but the role is insufficient |
| 404 | `not_found` | Missing, or not owned by the caller |
| 409 | `conflict` | State conflict (wrong status, expired hold) |
| 409 | `car_unavailable` | The exclusion constraint rejected the dates |
| 422 | `validation_error` | Pydantic validation failed |
| 502 | `storage_error` | S3 or presign failure |
| 500 | `internal_error` | Unhandled exception; check the request ID |

Validation errors include `details`, a list of `{loc, msg, type}`.

---

## Meta

### `GET /health`

Liveness. Does not touch dependencies.

```json
{"status": "ok", "version": "0.1.0", "commit": "dev", "environment": "local"}
```

### `GET /ready`

Readiness. Checks the database and both buckets.

```json
{"status": "ready", "checks": {"database": "ok", "storage": "ok"}}
```

Returns `503` with `"status": "degraded"` if a check fails.

### `GET /version`

```json
{"version": "0.1.0", "commit": "dev", "environment": "local"}
```

---

## Auth

### `POST /auth/register`

```json
{
  "email": "new@example.com",
  "password": "AtLeast8Chars",
  "full_name": "New Customer",
  "phone": "+1-555-0100"
}
```

`201` returns the user. The role is always `customer`; staff and admin are seeded or promoted by an operator.

### `POST /auth/login`

```json
{"email": "customer@driveeasy.dev", "password": "Customer123!"}
```

`200`:

```json
{
  "access_token": "eyJ...",
  "token_type": "bearer",
  "expires_in": 3600,
  "user": {
    "id": "…",
    "email": "customer@driveeasy.dev",
    "full_name": "Casey Morgan",
    "phone": null,
    "role": "customer",
    "is_active": true,
    "created_at": "…"
  }
}
```

Wrong email and wrong password return the same `401`, so the endpoint does not enumerate accounts.

### `GET /auth/me`

Returns the current user.

---

## Locations and cars

### `GET /locations`

```json
[
  {
    "id": "…",
    "name": "DriveEasy SFO",
    "city": "San Francisco",
    "address": "…",
    "timezone": "America/Los_Angeles"
  }
]
```

### `GET /cars`

| Query | Type | Notes |
|---|---|---|
| `location_id` | UUID | Optional |
| `category` | enum | `economy`, `compact`, `suv`, `luxury`, `van` |
| `seats_min` | int | 2–9 |
| `start_date` | date | Must be paired with `end_date` |
| `end_date` | date | Must be after `start_date` |
| `page` | int | Default 1 |
| `page_size` | int | Default 12, max 50 |

When dates are provided, cars with an overlapping `car_blocks` row are excluded. Availability is computed at query time, not cached.

```json
{
  "items": [
    {
      "id": "…",
      "make": "Toyota",
      "model": "Corolla",
      "year": 2025,
      "category": "compact",
      "transmission": "automatic",
      "fuel_type": "hybrid",
      "seats": 5,
      "daily_rate_cents": 5900,
      "status": "available",
      "description": "…",
      "location": {"id": "…", "name": "DriveEasy SFO", "city": "San Francisco", "address": "…", "timezone": "America/Los_Angeles"},
      "images": [],
      "image_url": null
    }
  ],
  "total": 12,
  "page": 1,
  "page_size": 12
}
```

### `GET /cars/{car_id}`

Returns one car. `404` if missing.

### `GET /cars/{car_id}/availability`

| Query | Notes |
|---|---|
| `start_date`, `end_date` | Optional; defaults to today + 90 days |

```json
{
  "car_id": "…",
  "blocked": [
    {"start_date": "2026-12-03", "end_date": "2026-12-06", "kind": "booking"},
    {"start_date": "2026-12-10", "end_date": "2026-12-12", "kind": "maintenance"}
  ]
}
```

Ranges are half-open: `[start, end)`.

---

## Bookings

All booking endpoints require authentication. Customers see only their own; staff and admin see all.

### `POST /bookings`

Creates a 15-minute hold. Send an `Idempotency-Key` header (any stable string; a UUID is conventional).

```http
POST /api/v1/bookings
Authorization: Bearer <token>
Idempotency-Key: 7f3c2a1e-...
Content-Type: application/json

{
  "car_id": "…",
  "pickup_location_id": "…",
  "dropoff_location_id": "…",
  "start_date": "2026-12-03",
  "end_date": "2026-12-06",
  "extras": {"gps": true, "child_seat": false}
}
```

`201` returns a `BookingDetail`. A replay with the same customer and key returns `200` with `Idempotent-Replay: true`.

Possible conflicts:

- `409 car_unavailable` — another booking or maintenance block overlaps.
- `409 conflict` — the car is retired or in maintenance, or the dates are invalid for another reason.
- `422 validation_error` — bad UUID, missing field, end date not after start.

### `GET /bookings`

| Query | Notes |
|---|---|
| `status` | `pending`, `confirmed`, `active`, `completed`, `cancelled`, `expired` |
| `page`, `page_size` | Default 1 / 20, max 50 |

Staff see every booking. Customers see their own.

### `GET /bookings/{booking_id}`

Returns `BookingDetail`, including payment, documents, and history. `404` if not found or not owned.

### `PATCH /bookings/{booking_id}`

Customers may change dates and extras while the booking is `pending` or `confirmed`. Staff may also change `status`.

```json
{
  "start_date": "2026-12-04",
  "end_date": "2026-12-07",
  "extras": {"gps": true}
}
```

Dates must be updated together. A date change moves the `car_blocks` row; if the new range overlaps, the constraint rejects it and the old dates remain.

Status transitions:

| From | Allowed to |
|---|---|
| `pending` | `confirmed` (prefer `/confirm`) |
| `confirmed` | `active`, `completed` |
| `active` | `completed` |
| `completed` | none |
| `cancelled` | none |
| `expired` | none |

Cancellation is not a status patch. Use `/cancel`.

### `POST /bookings/{booking_id}/confirm`

Captures the authorized payment and sets `confirmed`. A pending hold past `expires_at` returns `409` and is expired.

### `POST /bookings/{booking_id}/cancel`

Deletes the block, refunds the payment if it was captured or authorized, and sets `cancelled`. A completed booking cannot be cancelled.

### `GET /bookings/{booking_id}/history`

```json
[
  {
    "id": "…",
    "actor_id": "…",
    "action": "created",
    "field": null,
    "old_value": null,
    "new_value": null,
    "note": "Booking DE-261128-496AF2 created",
    "created_at": "…"
  }
]
```

---

## Documents

### `POST /bookings/{booking_id}/documents/presign`

```json
{
  "doc_type": "driver_license",
  "filename": "licence.pdf",
  "content_type": "application/pdf",
  "size_bytes": 48213
}
```

Allowed types: `driver_license`, `insurance`, `contract`. Allowed content types: `application/pdf`, `image/jpeg`, `image/png`. Max 10 MB.

`201`:

```json
{
  "document_id": "…",
  "upload_url": "https://…",
  "fields": {"key": "…", "Content-Type": "…", "policy": "…", "x-amz-…": "…"},
  "expires_in": 900,
  "s3_key": "bookings/…/…/licence.pdf"
}
```

The browser must POST a multipart form to `upload_url` with every field first, then the `file` part.

### `POST /bookings/{booking_id}/documents/{document_id}/confirm`

Verifies the object with `HEAD`, records its real size, and sets `uploaded`. Idempotent for `uploaded` and `verified`.

### `GET /bookings/{booking_id}/documents`

Returns document metadata, not download URLs.

### `GET /bookings/{booking_id}/documents/{document_id}/download`

```json
{"download_url": "https://…", "expires_in": 900}
```

Only for `uploaded` or `verified` documents. The URL forces an attachment download.

---

## Admin

Staff or admin unless noted.

### `GET /admin/cars`

Fleet inventory, including retired and maintenance cars. Supports `location_id`, `page`, `page_size`.

### `POST /admin/cars` (admin)

```json
{
  "location_id": "…",
  "make": "Polestar",
  "model": "2",
  "year": 2025,
  "category": "luxury",
  "transmission": "automatic",
  "fuel_type": "electric",
  "seats": 5,
  "daily_rate_cents": 12900,
  "description": "…"
}
```

### `PATCH /admin/cars/{car_id}` (admin)

Any subset of make, model, year, category, transmission, fuel_type, seats, daily_rate_cents, status, description.

### `POST /admin/cars/{car_id}/maintenance` (admin)

```json
{"start_date": "2026-12-10", "end_date": "2026-12-12", "reason": "Brake service"}
```

Creates a `car_blocks` row of kind `maintenance`. Overlap with a booking returns `409`.

### `POST /admin/cars/{car_id}/images/presign` (admin)

```json
{"filename": "polestar.jpg", "content_type": "image/jpeg", "size_bytes": 220000}
```

Allowed: JPEG, PNG, WebP, max 8 MB. Returns `upload_url`, `fields`, `s3_key`.

### `POST /admin/cars/{car_id}/images/confirm` (admin)

```json
{"s3_key": "cars/…/….jpg", "alt_text": "Polestar 2", "sort_order": 0}
```

The key must start with `cars/<car_id>/`.

### `GET /admin/bookings`

All bookings. Optional `customer_id`, `page`, `page_size`.

### `PATCH /admin/documents/{document_id}/verify`

```json
{"status": "verified", "note": "Checked against the licence photo"}
```

`status` must be `verified` or `rejected`. A document still `pending` cannot be verified.

---

## Pagination

List endpoints return:

```json
{"items": [], "total": 0, "page": 1, "page_size": 20}
```

`total` is the count before pagination. `page_size` is capped per endpoint.

---

## Idempotency details

- Scope: `(customer_id, idempotency_key)`.
- A replay returns the original booking, even if its status has changed.
- A missing key means no idempotency; the request proceeds normally.
- The key is not a lock. A different payload with the same key returns the original booking, so the client should generate a new key when the intent changes.

---

## Rate limits and timeouts

- WAF: 2,000 requests per 5 minutes per IP (default).
- ALB idle timeout: 60 seconds.
- Presigned URL lifetime: 900 seconds.
- JWT lifetime: 3,600 seconds.
- Hold lifetime: 900 seconds.
- Maximum rental: 30 days.

---

## Versioning

The path is versioned (`/api/v1`). Breaking changes should introduce `/api/v2`; additive fields are safe. The OpenAPI schema at `/openapi.json` is the source of truth for generated clients.
