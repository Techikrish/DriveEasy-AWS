# 04 · The booking guarantee

!!! abstract "Chapter goals"
    Explain why application-level availability checks race, how a PostgreSQL exclusion constraint closes the race, and how idempotency and expiry fit around it.

This is the most important chapter in the course. If you understand it, the rest of the architecture is mostly plumbing.

---

## The data model

```mermaid
erDiagram
    users ||--o{ bookings : places
    locations ||--o{ cars : hosts
    locations ||--o{ bookings : pickup
    cars ||--o{ car_blocks : has
    cars ||--o{ car_images : shows
    bookings ||--|| car_blocks : owns
    bookings ||--o{ booking_history : records
    bookings ||--o{ booking_documents : requires
    bookings ||--|| payments : charges

    users {
        uuid id PK
        string email UK
        string password_hash
        string role
    }
    cars {
        uuid id PK
        uuid location_id FK
        string make
        string model
        int year
        string category
        int daily_rate_cents
        string status
    }
    bookings {
        uuid id PK
        string reference UK
        uuid customer_id FK
        uuid car_id FK
        date start_date
        date end_date
        string status
        int total_cents
        string idempotency_key
        timestamptz expires_at
    }
    car_blocks {
        uuid id PK
        uuid car_id FK
        daterange period
        string kind
        uuid booking_id FK
    }
    booking_documents {
        uuid id PK
        uuid booking_id FK
        string doc_type
        string s3_key UK
        string status
    }
    payments {
        uuid id PK
        uuid booking_id FK
        int amount_cents
        string status
    }
```

The design has one deliberately unusual choice: **bookings do not own the availability range directly.** The range lives in `car_blocks`, and `car_blocks` is the only table with an exclusion constraint. Bookings, maintenance, and any future kind of block all share the same rule.

---

## The constraint

The migration enables `btree_gist` and creates:

```sql
CREATE TABLE car_blocks (
    id          uuid PRIMARY KEY,
    car_id      uuid NOT NULL REFERENCES cars (id) ON DELETE CASCADE,
    period      daterange NOT NULL,
    kind        varchar(20) NOT NULL,
    booking_id  uuid UNIQUE REFERENCES bookings (id) ON DELETE CASCADE,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT car_blocks_period_nonempty CHECK (NOT isempty(period)),
    CONSTRAINT car_blocks_no_overlap
        EXCLUDE USING gist (car_id WITH =, period WITH &&)
);
```

Read the constraint as:

> For rows in this table, if `car_id` is equal **and** `period` overlaps, reject the insert.

`WITH =` uses the GiST operator class for equality on `uuid` (provided by `btree_gist`). `WITH &&` uses the range overlap operator. The combination is a per-car no-overlap rule enforced by the index, not by a trigger.

Why not a `UNIQUE` constraint on `(car_id, period)`? Because equality is not the question. `[3, 6)` and `[6, 9)` are different ranges and should coexist. `[3, 6)` and `[5, 8)` are different ranges and must not. Only an overlap operator expresses that.

Why not a check constraint? Check constraints see one row at a time. They cannot compare against other rows. An exclusion constraint is the only declarative, multi-row, index-backed option in PostgreSQL.

---

## The transaction

The API does not check availability and then insert in separate steps. It inserts the block and lets the database decide:

```python
booking = Booking(...)
db.add(booking)
db.flush()

db.add(CarBlock(
    car_id=booking.car_id,
    period=Range(booking.start_date, booking.end_date, bounds="[)"),
    kind=BlockKind.BOOKING,
    booking_id=booking.id,
))
db.flush()

db.add(Payment(booking_id=booking.id, amount_cents=..., status=AUTHORIZED))
add_history(...)
db.commit()
```

If the block insert conflicts, SQLAlchemy raises `IntegrityError` with SQLSTATE `23P01`. The service rolls back and returns:

```json
{
  "error": {
    "code": "car_unavailable",
    "message": "Those dates are no longer available for this car",
    "request_id": "…",
    "details": null
  }
}
```

HTTP status: `409 Conflict`.

The booking, block, payment, and history are one transaction. There is no window where a block exists without a booking, or a payment exists without a block.

---

## Why the check-then-insert pattern fails

```mermaid
sequenceDiagram
    participant A as Request A
    participant B as Request B
    participant DB as PostgreSQL

    A->>DB: SELECT overlapping blocks (none)
    B->>DB: SELECT overlapping blocks (none)
    A->>DB: INSERT block [3,6)
    B->>DB: INSERT block [5,8)
    Note over DB: without a constraint, both commit
```

With the exclusion constraint, the second insert blocks on the index entry until the first transaction commits, then fails with `23P01`. The database serialises the conflicting writes; the application does not need a distributed lock.

This is also why the API is stateless. The guarantee does not depend on which instance handles the request, how many instances exist, or whether a previous instance crashed. It depends only on the database.

---

## Idempotency

A customer on a flaky connection taps **Hold this car** twice. Without protection, the second request could create a second booking (or a second conflict). The API accepts an `Idempotency-Key` header and stores it on the booking:

```sql
UNIQUE (customer_id, idempotency_key)
```

The flow:

1. If the key is missing, proceed normally.
2. Look up an existing booking for this customer and key. If found, return it with `200` and `Idempotent-Replay: true`.
3. Otherwise create the booking with the key.
4. If two requests race, the unique index lets one insert win. The loser catches `23505`, looks up the winner, and returns it.

The key is scoped to the customer, not global. Two customers can use the same UUID without interfering.

The frontend generates a key when the checkout payload changes and keeps it stable across retries. If the payload changes (different extras or dates), it generates a new key. That is the correct scope: the key identifies a particular intent, not a particular user session.

!!! warning "Idempotency is not a substitute for the constraint"
    A replay returns the original booking. A *different* request for the same dates still hits the exclusion constraint. The two mechanisms solve different problems: retries versus concurrency.

---

## Holds and expiry

A pending booking occupies the dates immediately. That is the point: the customer gets a real hold, not a maybe.

The row stores `expires_at = now() + 15 minutes`. A worker runs every 60 seconds:

```sql
SELECT ...
FROM bookings
WHERE status = 'pending'
  AND expires_at < now()
ORDER BY expires_at
LIMIT 100
FOR UPDATE SKIP LOCKED;
```

For each row it deletes the `car_blocks` entry, marks the booking `expired`, marks the payment `failed`, and writes history. `SKIP LOCKED` means two API instances can sweep at the same time without waiting on each other or double-processing a row.

Confirmation checks the clock again:

```python
if booking.expires_at is not None and booking.expires_at <= now():
    expire_one(...)
    raise ConflictError("This hold has expired. Please start a new booking.")
```

The worker is a safety net, not the source of truth. Even if the worker is down, a late confirmation cannot revive an expired hold.

---

## The state machine

```mermaid
stateDiagram-v2
    [*] --> pending: create hold
    pending --> confirmed: confirm + capture
    pending --> expired: hold elapses
    pending --> cancelled: customer cancels
    confirmed --> active: staff starts trip
    confirmed --> completed: staff completes early
    confirmed --> cancelled: customer cancels
    active --> completed: staff returns car
    completed --> [*]
    cancelled --> [*]
    expired --> [*]
```

Transitions are validated in the service, not just in the UI. A customer cannot set `status` at all; only staff can. The allowed map:

```python
{
    PENDING: {CONFIRMED},
    CONFIRMED: {ACTIVE, COMPLETED},
    ACTIVE: {COMPLETED},
    COMPLETED: set(),
    CANCELLED: set(),
    EXPIRED: set(),
}
```

Cancellation is a separate endpoint because it has side effects: delete the block, refund the payment, write history. A generic `PATCH status=cancelled` would make it too easy to forget one of them.

---

## Changing dates

A date change is not a simple update. It has to move the block:

1. Lock the booking row.
2. Check the booking is still editable (`pending` or `confirmed`).
3. Delete the old block or update its range.
4. Insert the new range.
5. Recalculate the quote.
6. Commit.

If the new range overlaps another booking, the constraint raises `23P01`, the transaction rolls back, and the old dates remain intact. The customer sees "The car is already booked for those dates."

This is a good example of why the block lives in its own table. Moving a booking means moving one row; the booking itself keeps its identity, reference, payment, and history.

---

## Pricing

Money is integer cents. No floats anywhere.

- Daily rate × rental days
- Plus extras: GPS 500, child seat 800, additional driver 1200 cents per day
- Tax: 10% of the subtotal, rounded half-up with integer arithmetic:

```python
tax_cents = (subtotal_cents * 1000 + 5_000) // 10_000
```

The `+ 5000` adds half a basis point before integer division, so `10.5` rounds up instead of relying on Python's banker's rounding. The quote is stored on the booking (`daily_rate_cents`, `extras_cents`, `tax_cents`, `total_cents`) so a later price change does not rewrite history.

---

## Lab: race fifty requests

Start the API and create a car and a customer. Then use the test suite's approach, or a small script:

```bash
.venv/bin/pytest tests/test_concurrency.py::test_fifty_concurrent_bookings_create_exactly_one -v
```

Expected:

```
1 passed
```

The test asserts:

```python
assert statuses.count(201) == 1
assert statuses.count(409) == 49
```

Now try it against a database without the constraint (remove it in a scratch copy) and watch the count change. The point is not that the test is clever; the point is that the database is doing the work.

You can also see the raw error:

```bash
docker compose exec db psql -U driveeasy -d driveeasy -c "
  insert into car_blocks (id, car_id, period, kind)
  values (gen_random_uuid(), '<car-id>', daterange('2026-12-03','2026-12-06'), 'maintenance');
"
```

Then insert an overlapping range:

```
ERROR: conflicting key value violates exclusion constraint "car_blocks_no_overlap"
SQL state: 23P01
```

---

## Common mistakes

| Mistake | Consequence |
|---|---|
| Check availability, then insert without the constraint | Double booking under load |
| Use `[start, end]` closed ranges | Back-to-back bookings conflict on the boundary day |
| Put maintenance in a separate table | Availability queries miss it; cars get booked in the shop |
| Use a process lock | Fails as soon as there are two API instances |
| Cache availability for 60 seconds | Sells the same car twice |
| Treat idempotency as a concurrency control | Replays are safe; different requests still race |
| Allow customers to PATCH `status` | Customers can mark their own booking completed or active |

---

## Check yourself

??? question "Why does the constraint use `car_id WITH =, period WITH &&` instead of a unique index?"
    Equality on the whole range would only reject identical ranges. Overlap is the real rule: `[3,6)` and `[5,8)` are different values but must conflict. `&&` is the range overlap operator.

??? question "What happens if two transactions insert overlapping blocks at the same time?"
    One insert acquires the index entry; the other waits. When the first commits, the second fails with `23P01`. If the first rolls back, the second can proceed.

??? question "Why is `booking_id` unique in `car_blocks`?"
    A booking should own at most one active block. The unique constraint prevents a bug from creating two blocks for the same booking, which would make cancellation ambiguous.

??? question "Why does the expiry worker use `FOR UPDATE SKIP LOCKED`?"
    Several API instances may sweep concurrently. `SKIP LOCKED` lets each worker claim different expired rows without blocking on rows another worker already holds.

??? question "How would you support a car being moved between locations?"
    Add a `location_id` to the block or a separate `car_movements` table. The exclusion constraint still applies to the car; location is an attribute of the trip, not part of the overlap key. The API would validate that the pickup location matches the car's location on the start date.

---

Next: [05 · Networking](05-networking.md)
