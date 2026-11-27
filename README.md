# DriveEasy

**A car-rental platform built to teach AWS end to end.** The application is deliberately small; the infrastructure and the failure labs are the point.

> **Status:** Checkpoint A — backend, local Postgres + S3-compatible storage, and the no-double-booking guarantee. The React UI, Terraform, CI/CD, diagrams, curriculum, and long-form article land in later checkpoints.

## What this project teaches

- VPC design across two Availability Zones
- Application Load Balancer, Auto Scaling, and health checks
- RDS PostgreSQL, transactions, exclusion constraints, Multi-AZ failover
- S3 presigned uploads and CloudFront delivery
- IAM, Secrets Manager, WAF, and least privilege
- CloudWatch logs, metrics, alarms, and failure injection
- Terraform and GitHub Actions with OIDC
- Cost control and teardown

## The core idea

A booking is only valid if the car is free for the whole date range. The database enforces that with a PostgreSQL exclusion constraint, so two concurrent requests cannot both win:

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE car_blocks (
    id          uuid PRIMARY KEY,
    car_id      uuid NOT NULL REFERENCES cars (id),
    period      daterange NOT NULL,
    kind        varchar(20) NOT NULL,
    booking_id  uuid UNIQUE REFERENCES bookings (id),
    CONSTRAINT car_blocks_no_overlap
        EXCLUDE USING gist (car_id WITH =, period WITH &&)
);
```

The API creates the booking, the `car_blocks` row, the payment, and the history entry in one transaction. A race returns `409 Conflict`, not a double booking. The same table also stores maintenance windows, so a car cannot be booked while it is in the shop.

Dates use half-open ranges: a booking from December 3 to December 6 occupies `[2026-12-03, 2026-12-06)`. The car can be picked up again on December 6.

## Quick start

Requirements: Python 3.12+, Docker, Make.

```bash
make up           # start Postgres + object storage, create buckets
make migrate      # create the schema (includes btree_gist)
make seed         # demo users, locations, cars
make api          # http://localhost:8000/docs
```

`make up` installs the Python environment on first run. If you prefer to do it explicitly:

```bash
make install
```

Demo accounts (created by `make seed`):

| Role | Email | Password |
|---|---|---|
| Customer | `customer@driveeasy.dev` | `Customer123!` |
| Staff | `staff@driveeasy.dev` | `Staff123!` |
| Admin | `admin@driveeasy.dev` | `Admin123!` |

Health checks:

```bash
curl http://localhost:8000/health
curl http://localhost:8000/ready
curl http://localhost:8000/version
```

`/health` is a liveness probe. `/ready` checks the database and both S3 buckets, and returns `503` if either dependency is unavailable.

## API surface

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/auth/register` | Create a customer account |
| POST | `/api/v1/auth/login` | Get a JWT |
| GET | `/api/v1/auth/me` | Current user |
| GET | `/api/v1/locations` | Rental locations |
| GET | `/api/v1/cars` | Search cars by location, dates, category, seats |
| GET | `/api/v1/cars/{id}` | Car detail |
| GET | `/api/v1/cars/{id}/availability` | Blocked date ranges |
| POST | `/api/v1/bookings` | Create a booking hold (supports `Idempotency-Key`) |
| GET | `/api/v1/bookings` | List my bookings (staff see all) |
| GET | `/api/v1/bookings/{id}` | Booking detail |
| PATCH | `/api/v1/bookings/{id}` | Update dates, extras, or staff-controlled status |
| POST | `/api/v1/bookings/{id}/confirm` | Capture payment and confirm a hold |
| POST | `/api/v1/bookings/{id}/cancel` | Cancel and release the dates |
| GET | `/api/v1/bookings/{id}/history` | Audit trail |
| POST | `/api/v1/bookings/{id}/documents/presign` | Get a presigned document upload |
| POST | `/api/v1/bookings/{id}/documents/{doc_id}/confirm` | Confirm the upload |
| GET | `/api/v1/bookings/{id}/documents` | List documents |
| GET | `/api/v1/bookings/{id}/documents/{doc_id}/download` | Short-lived download URL |
| GET | `/api/v1/admin/cars` | Fleet inventory (staff/admin) |
| POST | `/api/v1/admin/cars` | Create a car (admin) |
| PATCH | `/api/v1/admin/cars/{id}` | Update a car (admin) |
| POST | `/api/v1/admin/cars/{id}/maintenance` | Block dates for maintenance |
| POST | `/api/v1/admin/cars/{id}/images/presign` | Get a presigned car-photo upload |
| POST | `/api/v1/admin/cars/{id}/images/confirm` | Attach the uploaded photo |
| GET | `/api/v1/admin/bookings` | All bookings (staff/admin) |
| PATCH | `/api/v1/admin/documents/{id}/verify` | Verify or reject a document |

Errors have one shape:

```json
{
  "error": {
    "code": "car_unavailable",
    "message": "Those dates are no longer available for this car",
    "request_id": "0e3d...",
    "details": null
  }
}
```

## Project layout

```
app/
  api/routes/     HTTP endpoints
  core/           settings, logging, security, errors
  db/             engine, session, declarative base
  domain/         enums shared by models and schemas
  models/         SQLAlchemy models
  schemas/        Pydantic request/response models
  services/       booking, pricing, availability, storage, expiry
alembic/          schema migrations
tests/            API, concurrency, expiry, document, constraint tests
scripts/          seed and local bucket helpers
docker/           Postgres init + local object-store credentials
```

## Testing

```bash
make test
```

The suite currently has **47 tests**. The two that matter most:

- `tests/test_concurrency.py::test_fifty_concurrent_bookings_create_exactly_one` fires 50 simultaneous requests for the same car and dates. Exactly one gets `201`; the other 49 get `409 car_unavailable`.
- `tests/test_concurrency.py::test_concurrent_idempotent_retries_return_one_booking` fires 20 simultaneous retries with the same `Idempotency-Key`. Exactly one booking is created, and every response points at it.

Other coverage includes the raw database constraint, hold expiry, date-change conflicts, ownership checks, presigned document upload/download, admin maintenance windows, and S3-backed image uploads.

## Local services

| Service | Address | Credentials |
|---|---|---|
| Postgres | `localhost:5432` | `driveeasy` / `driveeasy` |
| S3 API | `http://localhost:8333` | `driveeasy` / `driveeasy-secret` |

Local development uses [SeaweedFS](https://github.com/seaweedfs/seaweedfs), a small S3-compatible object store. The API uses the same boto3 code path against Amazon S3 in production; only `S3_ENDPOINT_URL` and the credentials change. In AWS, leave the static S3 keys empty so boto3 uses the instance or task IAM role.

## Configuration

Copy `.env.example` to `.env` if you want to change defaults. The important settings:

| Variable | Default | Notes |
|---|---|---|
| `DATABASE_URL` | local Postgres | SQLAlchemy URL |
| `JWT_SECRET` | development value | Must be at least 32 bytes in production |
| `BOOKING_HOLD_MINUTES` | `15` | How long a pending hold survives |
| `MAX_RENTAL_DAYS` | `30` | Maximum rental length |
| `TAX_RATE_BASIS_POINTS` | `1000` | 10% demo tax |
| `ENABLE_EXPIRY_WORKER` | `true` | Sweeps expired holds in-process |
| `READINESS_CHECK_S3` | `true` | Include buckets in `/ready` |

Never commit `.env`.

## Design notes

- **One availability table.** Bookings and maintenance both write `car_blocks`. There is no second source of truth to drift.
- **The API is stateless.** The exclusion constraint, not an application lock, is what prevents double booking. That is why the guarantee survives multiple EC2 instances.
- **Holds expire.** A pending booking holds the car for 15 minutes. The expiry worker deletes the block and marks the payment failed. `FOR UPDATE SKIP LOCKED` makes the sweep safe across instances.
- **Idempotency is per customer.** A retry with the same key returns the original booking instead of creating a second one.
- **Documents are private.** The API returns short-lived presigned URLs; buckets are never public.
- **Logs are JSON.** One line per request with a request ID, ready for CloudWatch Logs Insights.

## License

MIT
