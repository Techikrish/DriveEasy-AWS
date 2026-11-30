# 03 · Local development

!!! abstract "Chapter goals"
    Run the full application without an AWS account, make a booking, inspect the database, and run the automated tests.

---

## What runs locally

```mermaid
flowchart LR
    Browser -->|5173| Vite[Vite dev server]
    Vite -->|/api proxy| API[FastAPI :8000]
    API -->|5432| PG[(PostgreSQL 16)]
    API -->|8333| S3[(S3-compatible storage)]
    API -->|worker| PG
```

The local stack has four processes:

| Process | Port | Purpose |
|---|---|---|
| PostgreSQL 16 | 5432 | The real database, including `btree_gist` |
| S3-compatible storage | 8333 | Media and document buckets |
| FastAPI | 8000 | The API and OpenAPI docs |
| Vite | 5173 | The React SPA with a dev proxy |

The database is not SQLite. The object store is not a mock. The tests exercise the same SQL and the same boto3 calls that run in AWS. That is why the local concurrency test is meaningful: it is the same exclusion constraint.

---

## Prerequisites

- Python **3.12+**
- Docker with Compose v2
- Make
- Node **20+** and npm
- About 2 GB of free disk for images and dependencies

Check:

```bash
python3 --version
docker --version
docker compose version
node --version
```

---

## First run

```bash
git clone <your-fork-url> driveeasy
cd driveeasy

make up
make migrate
make seed
make api
```

`make up` does three things:

1. Starts `postgres:16` and the S3-compatible service with Docker Compose.
2. Waits for PostgreSQL to accept connections.
3. Creates the local `driveeasy-media` and `driveeasy-docs` buckets.

`make migrate` runs Alembic. The first migration enables `btree_gist`, creates the tables, and adds the exclusion constraint.

`make seed` creates:

- 3 locations: San Francisco, Los Angeles, Seattle
- 3 users: customer, staff, admin
- 12 cars across five categories

The seed is idempotent. Running it twice does not duplicate rows.

In a second terminal:

```bash
cd web
npm install
npm run dev
```

Open <http://localhost:5173>. The API docs are at <http://localhost:8000/docs>.

---

## The first five minutes

1. **Search.** Leave the dates at their defaults. You should see 12 cars.
2. **Filter.** Choose San Francisco. The list narrows to four cars.
3. **Open a car.** Click a card. The detail page shows the blocked windows and a booking panel.
4. **Sign in.** Use the customer demo account. The header changes to "Casey" and "Sign out".
5. **Hold a car.** Pick dates, continue to checkout, accept the terms, and click **Hold this car for 15 minutes**.
6. **Confirm.** The confirmation page shows a live countdown. Click **Confirm and pay**.
7. **Inspect.** Open **My trips**, then the booking. You should see the receipt, documents, and an activity timeline.

The booking reference looks like `DE-261128-496AF2`: date plus a short random suffix. It is human-readable on purpose; support can ask for it without reading a UUID.

---

## Demo accounts

| Role | Email | Password |
|---|---|---|
| Customer | `customer@driveeasy.dev` | `Customer123!` |
| Staff | `staff@driveeasy.dev` | `Staff123!` |
| Admin | `admin@driveeasy.dev` | `Admin123!` |

The login page has one-click chips for each role. The seeded passwords are deliberately simple; they exist only in local development.

---

## Configuration

The API reads `.env` if present, otherwise it uses defaults that match Docker Compose. Copy the example if you want to change something:

```bash
cp .env.example .env
```

The settings that matter most:

| Variable | Default | Effect |
|---|---|---|
| `DATABASE_URL` | `postgresql+psycopg://driveeasy:driveeasy@localhost:5432/driveeasy` | SQLAlchemy connection |
| `JWT_SECRET` | dev value | Token signing; must be long in production |
| `S3_ENDPOINT_URL` | `http://localhost:8333` | Empty in AWS so boto3 uses the real endpoint |
| `S3_USE_PATH_STYLE` | `true` | Local storage uses path-style addressing |
| `BOOKING_HOLD_MINUTES` | `15` | Payment window |
| `TAX_RATE_BASIS_POINTS` | `1000` | 10% demo tax |
| `ENABLE_EXPIRY_WORKER` | `true` | Sweep expired holds in-process |
| `READINESS_CHECK_S3` | `true` | Include buckets in `/ready` |

Never commit `.env`. The repository ignores it.

---

## Inspecting the database

The most useful queries while learning:

```bash
docker compose exec db psql -U driveeasy -d driveeasy
```

```sql
-- What is blocking this car?
select b.period, b.kind, bk.reference
from car_blocks b
left join bookings bk on bk.id = b.booking_id
where b.car_id = '...'
order by b.period;

-- Confirm the constraint exists
select conname, pg_get_constraintdef(oid)
from pg_constraint
where conname = 'car_blocks_no_overlap';

-- Recent bookings and their payment state
select b.reference, b.status, p.status as payment, b.total_cents
from bookings b
left join payments p on p.booking_id = b.id
order by b.created_at desc
limit 10;
```

The constraint definition should look like:

```
EXCLUDE USING gist (car_id WITH =, period WITH &&)
```

If it is missing, the migration did not run or `btree_gist` was not available.

---

## Running the tests

```bash
make test
```

Expected tail:

```
47 passed, 1 warning in ~22s
```

The suite creates a separate `driveeasy_test` database and test buckets. It truncates tables between tests, so it will not touch your demo data.

The two headline tests:

```bash
.venv/bin/pytest tests/test_concurrency.py -v
```

- `test_fifty_concurrent_bookings_create_exactly_one` starts 50 threads against the same car and dates. Exactly one receives `201`; 49 receive `409`.
- `test_concurrent_idempotent_retries_return_one_booking` starts 20 threads with the same `Idempotency-Key`. All responses point at the same booking.

Run a single test with:

```bash
.venv/bin/pytest tests/test_booking_flow.py::test_create_booking -v
```

---

## Running the browser tests

```bash
cd web
npm run e2e
```

Playwright starts the API and Vite dev server if they are not already running, uses the system Chrome channel, and runs four journeys:

1. Public home, search, and car detail.
2. Mobile home.
3. Customer hold → confirm → inspect → cancel.
4. Admin fleet and reservations.

Screenshots are written to `docs/assets/screenshots/`. The test picks a random far-future date window so reruns do not collide with old bookings, and it cancels the booking at the end.

!!! tip "If Playwright cannot find Chrome"
    The config uses `channel: "chrome"` to avoid downloading a browser. Install Google Chrome, or change the channel to `chromium` and run `npx playwright install chromium`.

---

## Common local problems

| Symptom | Cause | Fix |
|---|---|---|
| `port 5432 is already allocated` | Another Postgres is running | Stop it, or change the port in `docker-compose.yml` and `DATABASE_URL` |
| `relation "car_blocks" does not exist` | Migrations not run | `make migrate` |
| `function btree_gist ... does not exist` | Extension missing | The migration creates it; check the DB user is superuser |
| `403` on document upload | Bucket or CORS misconfigured | Re-run `python scripts/ensure_buckets.py` |
| `EmailStr` rejects an address | Pydantic email validation | Use a real-looking domain such as `@example.com` |
| Seed creates 0 cars | Data already exists | That is expected; the seed is idempotent |
| `/ready` returns 503 | Postgres or a bucket is down | `docker compose ps`, then check the API log |

Logs:

```bash
docker compose logs -f db s3
# API runs in your terminal; use the JSON lines it prints
```

---

## Why not use SQLite for tests?

SQLite does not have GiST indexes, exclusion constraints, or the same transaction isolation behaviour. A SQLite test suite would pass while production double-booked. The local stack uses the same PostgreSQL major version as RDS, so the constraint, the `daterange` type, and `FOR UPDATE SKIP LOCKED` behave the same way.

The S3-compatible store is the same compromise: it speaks the S3 API, so boto3 signs the same requests. The AWS-specific parts (IAM roles, bucket policies, OAC) are tested in the deployment chapters, not locally.

---

## Lab: prove the constraint

1. Create a booking for a car for 10–13 December.
2. In `psql`, try to insert a second block for the same car for 12–14 December:

```sql
insert into car_blocks (id, car_id, period, kind)
values (gen_random_uuid(), '<car-id>', daterange('2026-12-12', '2026-12-14'), 'maintenance');
```

Expected:

```
ERROR: conflicting key value violates exclusion constraint "car_blocks_no_overlap"
DETAIL: Conflict with existing key (...).
SQL state: 23P01
```

3. Change the second range to 13–15 December. It succeeds, because the ranges touch at the boundary but do not overlap.

That is the entire guarantee, visible in one SQL prompt.

---

## Check yourself

??? question "Why does the test suite use a separate database?"
    Tests truncate tables and create fixtures. A separate `driveeasy_test` database keeps demo data intact and makes the suite safe to run repeatedly.

??? question "Why is the S3 endpoint configurable?"
    Locally, boto3 talks to an S3-compatible service on `localhost:8333`. In AWS, `S3_ENDPOINT_URL` is empty, so boto3 uses the regional S3 endpoint and the instance role. The application code does not change.

??? question "What does `make seed` do if the data already exists?"
    It finds existing rows by natural keys (location name, user email, car make/model/year) and leaves them alone. It is safe to run after a migration.

??? question "Why does the browser test use a random far-future date?"
    Previous runs leave cancelled bookings behind. A fixed window could collide with an old block. A random window far in the future makes collisions vanishingly unlikely while still exercising the real constraint.

---

Next: [04 · The booking guarantee](04-booking-guarantee.md)
