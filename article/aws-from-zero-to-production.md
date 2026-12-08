# AWS from Zero to Production: A Car Rental Platform That Can't Double-Book

**A hands-on guide to VPCs, load balancers, PostgreSQL constraints, private S3 uploads, Terraform, and the failure labs that make the architecture real.**

Most AWS tutorials teach you to launch a server and put a database behind it. The interesting part of production is not the happy path. It is what happens when two customers click **Book** at the same moment, when an instance disappears, when a database fails over, or when a file upload has to bypass your API without becoming public.

This article builds **DriveEasy**, a car-rental platform with a deliberately small application and a deliberately production-shaped AWS environment. The centrepiece is a database guarantee: the same car cannot be double-booked, even if fifty requests arrive at the same instant. PostgreSQL enforces it, not application code, so it survives retries, multiple instances, and a distributed system's messy reality.

The full repository, curriculum, diagrams, and labs live alongside this article. It is written for someone who has clicked around the AWS console but never built a VPC, and for someone who knows AWS but wants a constraint doing the work a distributed lock usually fakes.

> **What this is not:** a claim that a demo is a production system. Payments are simulated, identity verification is out of scope, and the stack is single-region. Every simplification is named. The parts that are not simplified — the database constraint, the private network, the IAM boundaries, the presigned upload flow, the Terraform graph, and the deployment pipeline — are the parts worth learning.

---

## The 2 a.m. problem

A rental company has a simple promise: if the website says the car is available, the car is available. The promise breaks in a predictable way.

Two customers open the same listing for a compact car in San Francisco, 3–6 December. Both see **Available**. Both click **Hold this car**. Two API requests arrive at almost the same time, on two different instances behind a load balancer. Each request does this:

1. Ask the database whether any booking overlaps 3–6 December for this car.
2. The answer is no.
3. Insert a booking.
4. Return success.

Request A checks, sees nothing, and inserts. Request B checks before A commits, also sees nothing, and inserts. The database accepts both because a plain `INSERT` has no opinion about time ranges. The customers get confirmations. The car gets rented twice. The support ticket arrives at 2 a.m.

The usual fixes are locks:

- **A process mutex.** Works until there is a second API instance.
- **A Redis lock.** Works until the lock expires while the first request is still writing, or Redis is unavailable, or someone forgets to use it in a new code path.
- **`SELECT ... FOR UPDATE` on the car row.** Better, but it serialises non-overlapping dates too, and is easy to bypass in a new endpoint.

Each fix puts the rule in a place that can drift from the data. The durable fix is to make overlapping rows impossible to store. PostgreSQL can do that with an exclusion constraint, and that is the spine of DriveEasy.

A rental site has three properties a ticket queue lacks:

- **Time ranges.** A booking occupies `[start, end)`, and overlap is the whole problem.
- **Scarce inventory.** A ticket can be duplicated; a car cannot.
- **Real files.** A driver's licence is private, larger than a JSON body, and should not pass through the API.

Those properties exercise the database, network, and storage in ways a CRUD demo does not.

---

## What you will build

A customer can search a real fleet by city and dates, view a car, hold it for fifteen minutes, confirm the booking, upload a licence or insurance certificate, and manage the trip. Staff can see every reservation, verify documents, and move a trip from confirmed to active to completed. Admins can add cars, change rates, retire vehicles, and block maintenance windows.

The stack:

| Layer | Choice |
|---|---|
| API | FastAPI, SQLAlchemy 2, Pydantic 2 |
| Database | PostgreSQL 16 |
| Frontend | React 19, TypeScript, Vite |
| Object storage | Amazon S3 |
| CDN | CloudFront with Origin Access Control |
| Edge security | AWS WAF |
| Compute | EC2 Auto Scaling group behind an Application Load Balancer |
| Database hosting | RDS PostgreSQL |
| Secrets | Secrets Manager |
| Observability | CloudWatch Logs, metrics, alarms, dashboard, SNS, Budget |
| Infrastructure | Terraform 1.9+ with one commented root and remote state |
| Delivery | GitHub Actions with OIDC, no long-lived AWS keys |
| Local runtime | Docker Compose with PostgreSQL and S3-compatible storage |

Two hostnames, two paths:

```text
app.example.com ──> CloudFront ──> private S3 bucket (React SPA)
api.example.com ──> Route 53 ──> WAF ──> ALB ──> EC2 (private) ──> RDS (private)
```

That split is deliberate: static assets and JSON have different caching, security, and failure characteristics.

![DriveEasy home page](../docs/assets/screenshots/01-home.png)

---

## Check yourself

**Why is a process mutex not enough?**

Because a load balancer can route the same car's requests to different API instances. A mutex only protects one process. The guarantee has to live somewhere shared.

**Why is a Redis lock risky?**

It adds a second source of truth and a new failure mode. The lock can expire while the first request is still writing, or Redis can be unavailable. It can work, but it has to be operated carefully, and it is easy to bypass.

**Why a car rental instead of a ticket queue?**

Time ranges, scarce inventory, and private files. A ticket queue can duplicate a ticket; a rental cannot duplicate a car. That forces the database, storage, and network lessons.

---

# Part 1 — Start with the failure, not the services

AWS has more than two hundred services. A tutorial that starts with a service list teaches you the menu, not the kitchen. Start with a failure you refuse to accept, then add only the services that prevent it.

For DriveEasy, the failure is a double booking. The requirements that follow from it are:

| Requirement | Consequence |
|---|---|
| No overlapping bookings | A database constraint, not an application check |
| Multiple API instances | A stateless API; no in-memory locks |
| Safe retries | An `Idempotency-Key` scoped to the customer |
| A payment window | A pending hold with an expiry |
| Private documents | Presigned S3 uploads and short-lived downloads |
| Staff and customers | JWT roles plus ownership checks |
| Maintenance | Maintenance rows share the booking constraint |
| Cheap demo | One NAT Gateway, single-AZ RDS by default |
| Reproducible | One Terraform root and remote state |
| Deploy without keys | GitHub OIDC and an instance profile |

Notice how many of these are not AWS decisions. The hardest one is a PostgreSQL decision. The cloud is where the app runs; the database is where the promise is kept.

## The data model

The schema has nine tables:

- `users` — customers, staff, admins.
- `locations` — pickup and drop-off offices.
- `cars` — the fleet, with category, transmission, fuel, seats, and daily rate.
- `car_images` — keys into the media bucket.
- `bookings` — the commercial record: customer, car, dates, price, status, hold expiry, idempotency key.
- `car_blocks` — the availability record: car, date range, kind (booking or maintenance), optional booking.
- `booking_history` — the audit trail.
- `booking_documents` — metadata for private files.
- `payments` — a simulated authorization/capture/refund lifecycle.

The unusual choice is that **bookings do not own the availability range directly**. The range lives in `car_blocks`, and `car_blocks` is the only table with an exclusion constraint. Bookings, maintenance, and any future kind of block all share the same rule.

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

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

`WITH =` uses the GiST operator class for equality on `uuid`, provided by `btree_gist`. `WITH &&` uses the range overlap operator. The combination is a per-car no-overlap rule enforced by the index, not by a trigger.

Why not a `UNIQUE` constraint on `(car_id, period)`? Because equality is not the question. `[3, 6)` and `[6, 9)` are different ranges and should coexist. `[3, 6)` and `[5, 8)` are different ranges and must not. Only an overlap operator expresses that.

Why not a check constraint? Check constraints see one row at a time. They cannot compare against other rows. An exclusion constraint is the only declarative, multi-row, index-backed option in PostgreSQL.

## Half-open ranges

A booking from 3 December to 6 December occupies `[2026-12-03, 2026-12-06)`. The car is occupied from the start date up to, but not including, the end date. A booking ending 6 December and another starting 6 December do not overlap. The customer returning the car on the 6th and the next customer picking it up on the 6th are compatible.

This is the same convention PostgreSQL ranges use, and it removes a whole class of off-by-one bugs. If you use closed ranges `[start, end]`, back-to-back rentals conflict on the boundary day, and someone eventually "fixes" it by subtracting a day in the application. That is how a database guarantee turns into a pile of date arithmetic.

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

## Why the check-then-insert pattern fails

```text
Request A: SELECT overlapping blocks -> none
Request B: SELECT overlapping blocks -> none
Request A: INSERT block [3,6)
Request B: INSERT block [5,8)
            without a constraint, both commit
```

With the exclusion constraint, the second insert blocks on the index entry until the first transaction commits, then fails with `23P01`. The database serialises the conflicting writes; the application does not need a distributed lock.

This is also why the API is stateless. The guarantee does not depend on which instance handles the request, how many instances exist, or whether a previous instance crashed. It depends only on the database.

## The test that proves it

The repository's most important test starts fifty threads against the same car and dates:

```python
assert statuses.count(201) == 1
assert statuses.count(409) == 49
```

Expected output:

```text
1 passed
```

The second test starts twenty threads with the same `Idempotency-Key` and asserts that every response points at the same booking.

If the constraint is missing, the first test becomes a double-booking test that fails loudly. That is the point: the test is not checking that the code is clever. It is checking that the database is doing the work.

# Part 2 — Make retries and holds boring

The constraint is the hard guarantee. Two softer mechanisms make it usable in a real UI: idempotency and expiry.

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

> **Idempotency is not a substitute for the constraint.** A replay returns the original booking. A different request for the same dates still hits the exclusion constraint. The two mechanisms solve different problems: retries versus concurrency.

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

## The state machine

```text
[*] -> pending: create hold
pending -> confirmed: confirm + capture
pending -> expired: hold elapses
pending -> cancelled: customer cancels
confirmed -> active: staff starts trip
confirmed -> completed: staff completes early
confirmed -> cancelled: customer cancels
active -> completed: staff returns car
completed -> [*]
cancelled -> [*]
expired -> [*]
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

## The first lab: race fifty requests

Start the local stack and run:

```bash
.venv/bin/pytest tests/test_concurrency.py::test_fifty_concurrent_bookings_create_exactly_one -v
```

Expected:

```text
1 passed
```

The test asserts exactly one `201` and forty-nine `409`s. Now try it against a database without the constraint (remove it in a scratch copy) and watch the count change. The point is not that the test is clever; the point is that the database is doing the work.

You can also see the raw error:

```bash
docker compose exec db psql -U driveeasy -d driveeasy -c "
  insert into car_blocks (id, car_id, period, kind)
  values (gen_random_uuid(), '<car-id>', daterange('2026-12-03','2026-12-06'), 'maintenance');
"
```

Then insert an overlapping range:

```text
ERROR: conflicting key value violates exclusion constraint "car_blocks_no_overlap"
SQL state: 23P01
```


# Part 3 — Build it locally before you touch AWS

The fastest way to learn AWS is to spend as little time as possible debugging the application in AWS. The local stack runs the real application, the real database, and an S3-compatible object store:

```text
Browser -> Vite :5173 -> FastAPI :8000 -> PostgreSQL :5432
                                      -> S3 API :8333
```

The database is not SQLite. The object store is not a mock. The tests exercise the same SQL and the same boto3 calls that run in AWS.

## Prerequisites

- Python 3.12+
- Docker with Compose v2
- Make
- Node 20+ and npm
- About 2 GB of free disk

## First run

```bash
git clone <your-fork-url> driveeasy
cd driveeasy

make up
make migrate
make seed
make api
```

`make up` starts PostgreSQL 16 and the S3-compatible service, waits for PostgreSQL, and creates the local media and document buckets. `make migrate` runs Alembic, including `btree_gist` and the exclusion constraint. `make seed` creates three locations, three users, and twelve cars. The seed is idempotent.

In a second terminal:

```bash
cd web
npm install
npm run dev
```

Open <http://localhost:5173>. The API docs are at <http://localhost:8000/docs>.

## The first five minutes

1. **Search.** Leave the dates at their defaults. You should see twelve cars.
2. **Filter.** Choose San Francisco. The list narrows to four cars.
3. **Open a car.** The detail page shows blocked windows and a booking panel.
4. **Sign in.** Use the customer demo account. The header changes to "Casey" and "Sign out".
5. **Hold a car.** Pick dates, continue to checkout, accept the terms, and click **Hold this car for 15 minutes**.
6. **Confirm.** The confirmation page shows a live countdown. Click **Confirm and pay**.
7. **Inspect.** Open **My trips**, then the booking. You should see the receipt, documents, and an activity timeline.

The booking reference looks like `DE-261128-496AF2`: date plus a short random suffix. It is human-readable on purpose; support can ask for it without reading a UUID.

## Demo accounts

| Role | Email | Password |
|---|---|---|
| Customer | `customer@driveeasy.dev` | `Customer123!` |
| Staff | `staff@driveeasy.dev` | `Staff123!` |
| Admin | `admin@driveeasy.dev` | `Admin123!` |

The seeded passwords are deliberately simple. They exist only in local development.

## The screens

| Search | Car detail |
|---|---|
| ![Search results](../docs/assets/screenshots/02-search-results.png) | ![Car detail](../docs/assets/screenshots/03-car-detail.png) |

| Checkout | Hold confirmation |
|---|---|
| ![Checkout](../docs/assets/screenshots/04-checkout.png) | ![Hold](../docs/assets/screenshots/05-hold-confirmation.png) |

| My trips | Fleet desk |
|---|---|
| ![My trips](../docs/assets/screenshots/07-my-trips.png) | ![Fleet desk](../docs/assets/screenshots/09-admin-fleet.png) |

## The test suite

```bash
make test
```

Expected tail:

```text
47 passed, 1 warning in ~22s
```

The suite creates a separate `driveeasy_test` database and test buckets. It truncates tables between tests, so it will not touch your demo data. The important cases:

| Test | What it proves |
|---|---|
| `test_fifty_concurrent_bookings_create_exactly_one` | Fifty simultaneous requests, one winner |
| `test_concurrent_idempotent_retries_return_one_booking` | Retries do not duplicate a hold |
| `test_overlapping_booking_is_rejected_by_database` | Raw SQL hits `23P01` |
| `test_maintenance_block_conflicts_with_booking` | One constraint covers both kinds |
| `test_expired_hold_releases_the_car` | The expiry worker frees dates |
| `test_document_upload_and_download` | Presign, upload, confirm, download |
| `test_customer_cannot_read_another_customers_booking` | Ownership checks |

The Playwright journeys cover the public site, a full customer booking (hold, confirm, cancel), the admin fleet desk, and a mobile viewport.

## Lab: prove the constraint

1. Create a booking for a car for 10–13 December.
2. In `psql`, try to insert a second block for the same car for 12–14 December:

```sql
insert into car_blocks (id, car_id, period, kind)
values (gen_random_uuid(), '<car-id>', daterange('2026-12-12', '2026-12-14'), 'maintenance');
```

Expected:

```text
ERROR: conflicting key value violates exclusion constraint "car_blocks_no_overlap"
DETAIL: Conflict with existing key (...).
SQL state: 23P01
```

3. Change the second range to 13–15 December. It succeeds, because the ranges touch at the boundary but do not overlap.

That is the entire guarantee, visible in one SQL prompt.

## Check yourself

**Why does the test suite use a separate database?**

Tests truncate tables and create fixtures. A separate `driveeasy_test` database keeps demo data intact and makes the suite safe to run repeatedly.

**Why is the S3 endpoint configurable?**

Locally, boto3 talks to an S3-compatible service on `localhost:8333`. In AWS, `S3_ENDPOINT_URL` is empty, so boto3 uses the regional S3 endpoint and the instance role. The application code does not change.

**What does `make seed` do if the data already exists?**

It finds existing rows by natural keys (location name, user email, car make/model/year) and leaves them alone. It is safe to run after a migration.

**Why does the browser test use a random far-future date?**

Previous runs leave cancelled bookings behind. A fixed window could collide with an old block. A random window far in the future makes collisions vanishingly unlikely while still exercising the real constraint.

---

# Part 4 — The network is the architecture

A VPC is not a checkbox. It is the set of boundaries that decide what can talk to what. DriveEasy uses `10.20.0.0/16`, split into `/20` subnets: four bits of subnetting gives sixteen subnets, enough for three tiers across two AZs plus room to grow.

| Tier | AZ A | AZ B | Route |
|---|---|---|---|
| Public | `10.20.0.0/20` | `10.20.16.0/20` | `0.0.0.0/0` to Internet Gateway |
| Application | `10.20.32.0/20` | `10.20.48.0/20` | `0.0.0.0/0` to NAT Gateway |
| Data | `10.20.64.0/20` | `10.20.80.0/20` | `0.0.0.0/0` to NAT Gateway |

A `/20` has 4,091 usable IPs. That is far more than the demo needs, but it leaves space for a second environment or a larger fleet without re-addressing. AWS reserves five addresses per subnet.

```text
Internet
   |
Internet Gateway
   |             \
Public A          Public B
 |                  |
ALB node          ALB node
 |
NAT Gateway
 |             \
App A          App B
 |              |
RDS primary ----+---- RDS standby (Multi-AZ)
 |
S3 gateway endpoint
```

The ALB spans both public subnets. The Auto Scaling group spans both app subnets. The RDS subnet group spans both data subnets. That is what makes an AZ failure survivable: each tier has a presence in both zones.

## Why three tiers?

A common shortcut is two subnets: public and private, with the database in the private subnet. That works, but it conflates two different security boundaries:

- The app tier needs outbound internet access (S3, Secrets Manager, package installs at boot).
- The data tier should have no outbound internet path and no reason to initiate connections.

Separate data subnets let you give RDS a route table with no default route at all. The database can still be reached from the app subnets over the local VPC route, but it cannot call out.

In this stack, the data subnets share the app route tables, so they have a NAT route. A stricter layout gives the data tier its own route table with only the local route. The database security group already blocks outbound traffic; adding that second boundary is a good first exercise.

## The NAT Gateway decision

A NAT Gateway costs roughly **$0.045 per hour** plus data processing. One gateway is about **$33/month**; two are about **$66/month**. For a demo, the configuration defaults to one:

```hcl
single_nat_gateway = true
```

The trade-off: if the NAT Gateway's AZ fails, the other app subnet loses outbound internet. The S3 gateway endpoint is regional, but package installs, Secrets Manager calls, and log shipping fail until NAT recovers.

For production, set:

```hcl
single_nat_gateway = false
```

Terraform then creates one NAT Gateway per AZ and a route table per AZ pointing at the local one. That is the correct availability posture. It is also the single biggest line item in the demo bill, which is why the default is cheap.

## The S3 gateway endpoint

S3 traffic from the private subnets goes through a **gateway VPC endpoint**, not the NAT Gateway. The endpoint is attached to the private route tables and adds a route for the S3 prefix list. Benefits:

- No NAT data-processing charges for uploads, downloads, or release tarballs.
- Traffic stays on the AWS network.
- The bucket policy can restrict access to the VPC endpoint if you want.

The endpoint is regional. It does not need an ENI or a security group. It is one of the few AWS cost wins that is also a security win.

Secrets Manager, CloudWatch, and SSM do not have a gateway endpoint in this stack; they go through NAT. Interface endpoints would remove that dependency but add per-AZ ENIs and hourly cost. For a demo, NAT is the simpler trade.

## Security groups

Security groups are stateful firewalls attached to ENIs. The stack uses three, with rules that reference other groups rather than CIDR blocks wherever possible.

| Group | Inbound | Outbound |
|---|---|---|
| `alb` | 80, 443 from `0.0.0.0/0` | 8000 to `app` group |
| `app` | 8000 from `alb` group | 5432 to `db`; 443 to internet; DNS to resolver; NTP to time sync |
| `db` | 5432 from `app` group | none |

```text
Internet --> alb SG (80/443)
alb SG --> app SG (8000)
app SG --> db SG (5432)
app SG --> AWS APIs (443 via NAT)
```

A group reference means "any ENI with this group," not an IP range. When the Auto Scaling group adds an instance, it automatically gets the app group and can talk to the database. When an instance is replaced, the old ENI disappears and the rule follows the group, not the IP.

The database group has no outbound rules. That is intentional: RDS does not initiate connections. If you add a rule, ask what it is for.

## Lab: prove the database is private

You need a deployed stack and the instance ID from the Auto Scaling group.

1. Find an instance:

```bash
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$(terraform output -raw autoscaling_group_name)" \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text
```

2. Start a Session Manager shell (no SSH key, no bastion):

```bash
aws ssm start-session --target <instance-id>
```

3. From the instance, resolve the database endpoint and try to connect:

```bash
getent hosts <database-endpoint>
timeout 5 bash -c '</dev/tcp/<database-endpoint>/5432' && echo open || echo closed
```

The app instance should succeed because it is in the app security group.

4. From your laptop, try the same host and port. It should time out. The RDS endpoint is a private DNS name; even if it resolves, the security group has no rule for your IP.

5. In the RDS console, confirm **Publicly accessible = No**.

Expected conclusion: the only path to 5432 is from an ENI in the app security group.


# Part 5 — Compute that can lose an instance

The API runs on EC2 instances in an Auto Scaling group behind an Application Load Balancer. That sentence contains a lot of machinery. Here is what each piece does.

| Resource | Purpose |
|---|---|
| `aws_lb` | Internet-facing ALB in two public subnets |
| `aws_lb_target_group` | Health checks and routing to instance targets on port 8000 |
| `aws_lb_listener` | HTTP :80, redirects to HTTPS when a certificate exists |
| `aws_lb_listener` | HTTPS :443 with TLS 1.2+ policy |
| `aws_launch_template` | AMI, instance type, IAM profile, security group, 20 GB encrypted gp3, user data |
| `aws_autoscaling_group` | Min 1, desired 1, max 3; ELB health checks; rolling instance refresh |
| `aws_autoscaling_policy` | Target tracking at 60% average CPU |

## Health checks: three different things

People say "health check" and mean one of three checks:

| Check | Who runs it | What it answers |
|---|---|---|
| EC2 status check | AWS hypervisor | Is the VM and network reachable? |
| ALB target health check | Load balancer | Is the app answering `GET /health` with 200? |
| ASG health check | Auto Scaling | Should this instance be replaced? |

The target group checks `/health` every 15 seconds, with a 5-second timeout, two successes to become healthy, and three failures to become unhealthy. The ASG uses `health_check_type = "ELB"`, so an instance that the ALB marks unhealthy is replaced even if the VM is running.

`/health` is deliberately cheap: it returns 200 without touching the database. That is correct for a liveness check. If it checked the database, a brief RDS hiccup would cause the ASG to terminate every instance at once.

`/ready` is the dependency check: database plus both S3 buckets. It returns 503 when something is down. You can use it for deployment gates or a separate readiness probe, but it should not drive instance replacement.

> **Do not put `/ready` behind the ALB health check.** A database failover would mark every instance unhealthy and trigger a replacement storm. Liveness and readiness are different questions. The ALB asks the liveness question.

## User data: what happens at boot

The full script is in `infra/user_data.sh.tftpl`. The sequence:

1. Log everything to `/var/log/driveeasy-bootstrap.log` and the system journal.
2. `dnf update`, install Python 3.12, pip, tar, gzip, jq, the CloudWatch agent, and the AWS CLI.
3. Create the `driveeasy` system user and `/opt/driveeasy`.
4. Download `s3://<artifacts>/releases/<version>/driveeasy-api.tar.gz`.
5. Extract it and create a virtualenv.
6. Read the database URL from Secrets Manager.
7. Read the JWT secret from Secrets Manager.
8. Write `/etc/driveeasy/api.env` with mode `0640`, owned by `root:driveeasy`.
9. Write a systemd unit that runs `alembic upgrade head` before starting uvicorn with two workers.
10. Configure the CloudWatch agent to ship `/var/log/driveeasy/api.log`.
11. Enable and start the service.

The important property: **the instance can bootstrap itself from an empty AMI using only its IAM role.** There is no configuration management server, no SSH key, and no secret in the launch template.

A simplified version of the systemd unit:

```ini
[Service]
Type=simple
User=driveeasy
WorkingDirectory=/opt/driveeasy
EnvironmentFile=/etc/driveeasy/api.env
ExecStartPre=/opt/driveeasy/venv/bin/alembic upgrade head
ExecStart=/opt/driveeasy/venv/bin/uvicorn app.main:app \
  --host 0.0.0.0 --port 8000 --workers 2 \
  --proxy-headers --forwarded-allow-ips=*
Restart=always
RestartSec=5
```

`ExecStartPre` runs migrations on every boot. That is convenient for a demo and safe because Alembic is idempotent when the schema is current. In a larger system you would run migrations as a separate deploy step so a bad migration cannot take down every new instance at once.

## Auto Scaling

The ASG starts with one instance and can grow to three. The scaling policy targets 60% average CPU:

```hcl
predefined_metric_type = "ASGAverageCPUUtilization"
target_value           = 60
```

That is a blunt instrument. A booking API is more likely to be limited by database connections than CPU. A production policy would use ALB request count per target or queue depth, and would set a maximum that the database can actually handle. The demo keeps CPU because it is easy to trigger with a load test.

The ASG spans both app subnets. When it scales, new instances land in either AZ. The ALB registers them automatically through the target group.

`health_check_grace_period = 600` gives a new instance ten minutes to boot, install dependencies, run migrations, and start uvicorn before the ALB starts counting failures. That is deliberately generous: `dnf update` and `pip install` are slow on a `t3.micro`. A real image would bake dependencies into the AMI and boot in seconds.

## Deploying a new release

The pipeline does not SSH into instances. It uploads a tarball and asks the ASG to replace them:

```bash
aws s3 cp dist/driveeasy-api.tar.gz \
  s3://$ARTIFACTS_BUCKET/releases/latest/driveeasy-api.tar.gz

aws autoscaling start-instance-refresh \
  --auto-scaling-group-name "$ASG_NAME" \
  --preferences '{"MinHealthyPercentage":50,"InstanceWarmup":120}'
```

With `MinHealthyPercentage: 50` and one desired instance, the ASG launches a replacement before terminating the old one. The ALB keeps sending traffic to the old instance until the new one passes health checks. That is a rolling deployment with a brief period of double capacity.

The launch template uses `version = "$Latest"`, so new instances pick up the current template. The tarball path is `releases/latest` by default; `artifact_version` can pin a specific release for a rollback.

Rollback is the same operation with an older tarball or an older launch template version. There is no blue/green environment, but the instance refresh gives you most of the safety for a fraction of the complexity.

## Lab: kill an instance

You need a deployed stack with at least one healthy instance.

1. Watch target health:

```bash
aws elbv2 describe-target-health \
  --target-group-arn <target-group-arn> \
  --query 'TargetHealthDescriptions[].TargetHealth.State'
```

2. Terminate the instance:

```bash
aws ec2 terminate-instances --instance-ids <instance-id>
```

3. Watch the ASG:

```bash
watch -n 5 'aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "'"$ASG_NAME"'" \
  --query "AutoScalingGroups[0].Instances[].[InstanceId,LifecycleState,HealthStatus]" \
  --output table'
```

Expected sequence:

- The terminated instance leaves the target group.
- The ALB has no healthy target for a short window if the ASG is at desired capacity 1.
- The ASG launches a replacement, bootstraps it, and registers it.
- `/health` returns 200 again.

With `app_desired_capacity = 2`, the ALB keeps serving from the survivor and the user sees no error. That is the lesson: availability is a function of redundancy, not of how fast the replacement boots.

4. Check the bootstrap log on the replacement:

```bash
aws ssm start-session --target <new-instance-id>
sudo tail -50 /var/log/driveeasy-bootstrap.log
```

You should see the S3 download, secret fetch, pip install, migration, and `systemctl start`.


# Part 6 — The database and the secret

RDS is the part of the stack that holds the promise. The Terraform is deliberately honest about the demo trade-offs:

```hcl
resource "aws_db_instance" "this" {
  engine         = "postgres"
  engine_version = "16"
  instance_class = "db.t4g.micro"

  db_name  = "driveeasy"
  username = "driveeasy"
  password = random_password.db.result
  port     = 5432

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  storage_encrypted     = true

  multi_az                = var.db_multi_az
  backup_retention_period = 7
  deletion_protection     = var.db_deletion_protection
  skip_final_snapshot     = var.db_skip_final_snapshot
}
```

| Setting | Default | Production |
|---|---|---|
| `multi_az` | `false` | `true` |
| `backup_retention_period` | 7 days | 14–35 days |
| `deletion_protection` | `false` | `true` |
| `skip_final_snapshot` | `true` | `false` |
| `performance_insights_enabled` | `false` | `true` |
| `monitoring_interval` | 0 | 60 seconds |

Most are variables; the rest are obvious edits. The instance is in a DB subnet group spanning both data subnets. `publicly_accessible = false` means RDS gets a private DNS name and no public IP. The security group accepts 5432 only from the app security group.

## Storage and encryption

- **gp3** with 20 GB allocated and autoscaling to 100 GB. gp3 is cheaper and more predictable than gp2 for this workload.
- **Encryption at rest** is on. RDS encrypts the storage, automated backups, read replicas, and snapshots.
- **Encryption in transit** is enforced by the connection string: `?sslmode=require`.
- **Automated backups** are retained for 7 days. Point-in-time recovery can restore to any second in that window.
- **CloudWatch log export** for PostgreSQL logs is enabled. Slow query logs and connection errors land in CloudWatch.

The database name, username, and password are generated or configured. The password is a 32-character random string with no special characters, because special characters in a URL would need escaping and create a class of bugs that has nothing to do with the lesson. In a real system, use a secret with the full character set and URL-encode it correctly.

## The secret

Terraform creates a Secrets Manager secret with a JSON payload:

```json
{
  "username": "driveeasy",
  "password": "...",
  "host": "driveeasy-demo-db.abc123.us-east-1.rds.amazonaws.com",
  "port": 5432,
  "dbname": "driveeasy",
  "url": "postgresql+psycopg://driveeasy:...@host:5432/driveeasy?sslmode=require"
}
```

The EC2 user data fetches it at boot:

```bash
DB_SECRET=$(aws secretsmanager get-secret-value \
  --secret-id "$DB_SECRET_ARN" --region "$REGION" \
  --query SecretString --output text)
DB_URL=$(printf '%s' "$DB_SECRET" | jq -r .url)
```

Then writes `DATABASE_URL` into `/etc/driveeasy/api.env`, which is mode `0640` and owned by `root:driveeasy`. The application reads it through Pydantic settings. The password never appears in the launch template, the AMI, the repository, or the Terraform plan output (it is marked sensitive).

> **The secret is still in Terraform state.** `random_password` and the secret version are stored in the state file. Treat the state bucket as sensitive: encrypt it, restrict access, and enable versioning. This is one reason the bootstrap stack creates a dedicated state bucket with public access blocked.

A separate secret holds the JWT signing key. It is generated by Terraform and fetched the same way. Rotating it invalidates existing tokens, which is the intended effect.

## Migrations

Alembic runs before uvicorn starts:

```ini
ExecStartPre=/opt/driveeasy/venv/bin/alembic upgrade head
```

The migration that matters most creates `btree_gist` and the exclusion constraint. If it fails, the service does not start, which is the correct behaviour: an API without the guarantee should not accept bookings.

For local development:

```bash
make migrate
.venv/bin/alembic check      # is the schema in sync with the models?
.venv/bin/alembic history
```

For production, a dedicated migration job is safer than running migrations on every instance boot. With two instances starting at once, both may try to migrate; Alembic's version table and PostgreSQL locks make this mostly safe, but a dedicated step is easier to reason about.

## Lab: failover

This lab requires `db_multi_az = true` and a second apply. Expect the apply to take 10–20 minutes.

1. Confirm the current AZ:

```bash
aws rds describe-db-instances \
  --db-instance-identifier <identifier> \
  --query 'DBInstances[0].AvailabilityZone'
```

2. Force a failover:

```bash
aws rds reboot-db-instance \
  --db-instance-identifier <identifier> \
  --force-failover
```

3. Watch the instance status:

```bash
watch -n 10 'aws rds describe-db-instances \
  --db-instance-identifier <identifier> \
  --query "DBInstances[0].[DBInstanceStatus,AvailabilityZone]"'
```

Expected:

- Status moves through `rebooting` to `available`.
- The AZ changes to the standby's zone.
- The DNS endpoint stays the same; RDS updates the DNS record.
- The API sees a brief window of connection errors, then recovers. The ALB health check stays green because `/health` does not touch the database.

4. Check the API logs for `OperationalError` or `connection refused`. A few errors are expected; a sustained outage is not.

5. Run a booking after recovery. The data is intact because the standby was synchronously replicated.

> **DNS caching.** Some clients cache DNS longer than the RDS TTL. If the API keeps connecting to the old IP after failover, restart the service or reduce the client DNS cache. This is a real operational issue, not a Terraform bug.

## Check yourself

**Why does the API not need the database password in an environment variable on the host?**

It fetches the secret at boot using the instance role and writes it to a root-owned env file. The password exists on the host only after boot, and only the service user can read it.

**What does `sslmode=require` protect against inside a private VPC?**

It encrypts the connection between the app and RDS, so a compromised network path or a misconfigured proxy cannot read credentials or data. It also satisfies compliance baselines that require encryption in transit.

**Why does a Multi-AZ failover not change the endpoint?**

RDS moves the elastic network interface and updates the DNS record to the standby. Clients keep using the same hostname; the DNS TTL controls how quickly they see the new address.

**What is the risk of running `alembic upgrade head` in `ExecStartPre` on every instance?**

Several instances may start at once and race the migration. Alembic uses a version table and PostgreSQL locks, but a long migration can block boots and cause a replacement loop. A dedicated migration step is safer.

---

# Part 7 — Files, the edge, and the things that should never be public

The application stores four kinds of objects:

| Bucket | Contents | Access |
|---|---|---|
| Web | React build | CloudFront only, via OAC |
| Media | Car photos | Presigned GET, admin upload |
| Documents | Licences, insurance, contracts | Presigned POST/GET, owner and staff |
| Artifacts | API release tarballs | EC2 instance role, deploy role |

None of them allow public access. All four enable versioning, SSE-S3 encryption, and a policy that denies requests over plain HTTP. The artifacts bucket expires non-current versions after 30 days and aborts incomplete multipart uploads after 7 days.

## Why uploads bypass the API

The naive upload path is:

```text
Browser -> POST /documents (multipart) -> FastAPI -> S3
```

That works for a small file on a fast connection. It falls over when:

- The file is 10 MB and the API has a 30-second timeout.
- Two uvicorn workers are busy streaming bytes instead of serving JSON.
- The ALB buffers the body, doubling memory.
- The request passes through WAF, which has a body inspection limit.
- The API has to hold the file in memory to validate it.

DriveEasy uses a **presigned POST** instead:

```text
Browser -> API: POST /bookings/{id}/documents/presign
API -> API: auth, ownership, type, size
API -> Browser: upload_url + fields + document_id
Browser -> S3: multipart POST with signed fields
S3 -> Browser: 204 No Content
Browser -> API: POST /documents/{id}/confirm
API -> S3: HEAD object
API -> API: status=uploaded, history
API -> Browser: document metadata
```

The API never sees the bytes. It authorizes the upload, chooses the key, and later verifies that an object exists at that key. The browser talks directly to S3, which is why the bucket needs a CORS rule that allows the app origin and the `POST` method.

A presigned POST is not a presigned PUT. The POST policy includes conditions:

```python
client.generate_presigned_post(
    Bucket=docs_bucket,
    Key=key,
    Fields={"Content-Type": content_type},
    Conditions=[
        {"Content-Type": content_type},
        ["content-length-range", 1, max_bytes],
        {"key": key},
    ],
    ExpiresIn=900,
)
```

The browser must send every returned field **before** the file part. If it changes the key or content type, S3 rejects the upload. The size condition is enforced by S3, not by the client.

## Key layout and ownership

```text
bookings/<booking_id>/<document_id>/<safe-filename>
cars/<car_id>/<random-hex>/<safe-filename>
releases/<version>/driveeasy-api.tar.gz
releases/latest/driveeasy-api.tar.gz
```

The key embeds the booking or car ID, which gives the API a cheap ownership check. `confirm_document` verifies that the document row belongs to the booking in the URL. `confirm_car_image` verifies the key starts with `cars/<car_id>/`. A customer cannot confirm a document into someone else's booking by guessing a key.

`safe_filename` strips directory components and replaces anything outside `[A-Za-z0-9._-]`. It also rejects an empty result. This prevents path traversal and header injection in the `Content-Disposition` of a download.

The document ID is generated by the API before the upload, so the key is fixed and the row exists in `pending` state while the browser uploads. If the browser disappears, the row stays pending; a later cleanup job could delete pending rows and their objects. The demo leaves them, because a pending document is harmless and the bucket lifecycle can handle old objects.

## Confirming an upload

S3 returning `204` is not enough. The browser could lie, the upload could be truncated, or the object could be replaced. The confirm endpoint calls `HEAD`:

```python
head = storage.head_object(bucket, document.s3_key)
actual_size = int(head.get("ContentLength", 0))
if actual_size <= 0 or actual_size > settings.max_document_bytes:
    storage.delete_object(bucket, key)
    document.status = DocumentStatus.REJECTED
    raise ValidationError("The uploaded file has an invalid size")
```

This is a real check against the stored object, not against the client's claim. The stored `size_bytes` is updated to the actual value. The status moves from `pending` to `uploaded`, and a history row records the filename.

The demo validates content type at presign time but does not inspect the bytes. A production system would add:

- A virus scan triggered by an S3 event.
- Magic-byte validation (a `.pdf` that is actually an executable).
- Image re-encoding to strip metadata.
- A separate quarantine bucket.

Those are listed as production upgrades, not hidden.

## CloudFront and the SPA

The SPA distribution has one origin: the private web bucket, reached through OAC. The default cache behavior uses two AWS-managed policies:

- **CachingOptimized** for the default TTL and compression.
- **SecurityHeadersPolicy** for HSTS, `X-Content-Type-Options`, `X-Frame-Options`, and a referrer policy.

The distribution sets `default_root_object = "index.html"`. React Router owns the client-side routes, so a request for `/trips/123` must return `index.html` with a `200`, not an S3 `403`. Two custom error responses do that:

```hcl
custom_error_response {
  error_code         = 403
  response_code      = 200
  response_page_path = "/index.html"
}

custom_error_response {
  error_code         = 404
  response_code      = 200
  response_page_path = "/index.html"
}
```

This is the standard SPA pattern. The trade-off: a genuinely missing asset also returns the HTML shell with `200`. The browser then fails to parse HTML as JavaScript. That is acceptable for a small SPA; a stricter setup would use a CloudFront Function to rewrite only paths without a file extension.

> **Do not cache `index.html`.** `deploy_web.sh` uploads hashed assets with `max-age=31536000, immutable` and `index.html` with `no-cache, no-store, must-revalidate`. If `index.html` is cached, users keep loading an old bundle that references deleted asset hashes. The invalidation is a belt-and-braces measure, not the primary cache strategy.

## WAF

The web ACL has four rules, evaluated in order:

| Priority | Rule | Action |
|---|---|---|
| 0 | Per-IP rate limit, 2,000 requests per 5 minutes | Block |
| 1 | AWSManagedRulesCommonRuleSet | Block on match |
| 2 | AWSManagedRulesKnownBadInputsRuleSet | Block on match |
| 3 | AWSManagedRulesAmazonIpReputationList | Block on match |

The rate limit is low enough to trigger in a lab and high enough not to bother a human. A real API would tune it per route and per authenticated user. NAT and corporate proxies can put many users behind one IP, so a naive per-IP limit can block legitimate traffic.

WAF logs are not enabled by default. To debug a block, log to CloudWatch or S3 and inspect `action`, `terminatingRuleId`, and the headers. Without logs, a WAF `403` looks like an app `403`.

> **WAF is not a substitute for application authorization.** WAF blocks patterns and volume. It cannot know that booking `abc` belongs to customer `xyz`. The API still checks ownership on every request.

## Lab: upload a document

You need the API and web app running, and a confirmed booking owned by the customer.

1. Sign in as the customer and open the booking.
2. In the documents panel, choose a small PDF or PNG.
3. Watch the browser network tab. You should see:
   - `POST /api/v1/bookings/<id>/documents/presign` to `201`
   - `POST https://<bucket>.s3...` to `204`
   - `POST /api/v1/bookings/<id>/documents/<doc_id>/confirm` to `200`
4. Refresh the page. The document should still be listed, with status `uploaded`.
5. Sign in as staff, open the reservation, and verify the document.
6. Sign back in as the customer and download it. The download URL should expire in 15 minutes.

Expected database state:

```sql
select doc_type, status, filename, size_bytes
from booking_documents
where booking_id = '<booking-id>';
```

```text
 driver_license | verified | licence.pdf | 48213
```

# Part 8 — Observability, cost, and the bill you did not plan for

The stack gives you four feedback loops:

| Signal | Source | Where it goes |
|---|---|---|
| Request logs | FastAPI JSON formatter | `/var/log/driveeasy/api.log` to CloudWatch Logs |
| Metrics | ALB, EC2, RDS, WAF | CloudWatch metrics |
| Alarms | Terraform | SNS topic to email |
| Dashboard | Terraform | One CloudWatch dashboard |

There is no tracing, no Prometheus, and no third-party APM. For a demo, the goal is to make the request path legible without adding agents. The JSON log line is the primary debugging tool; the alarms are the smoke detector.

## The JSON log line

Every request produces one line:

```json
{
  "timestamp": "2026-11-28T18:42:11.318204+00:00",
  "level": "INFO",
  "logger": "driveeasy.request",
  "message": "request completed",
  "request_id": "2e6f5f0c-6b1e-4a6f-8a4d-3f6a1c9b0e77",
  "event": "request.completed",
  "method": "POST",
  "path": "/api/v1/bookings",
  "status_code": 201,
  "duration_ms": 41.72
}
```

The formatter includes a fixed allowlist of extra fields. It does not dump request bodies, headers, or query strings. That is deliberate: a booking request contains a JWT in the `Authorization` header and personal data in the body. Logging either would create a privacy problem.

`request_id` comes from the incoming `X-Request-ID` if present, otherwise a new UUID. The response echoes it in the `X-Request-ID` header. A customer support ticket can include the ID, and you can find the exact request in CloudWatch.

The error handler logs the exception with a stack trace, but the response only contains a generic message and the request ID. Stack traces belong in logs, not in HTTP responses.

## Logs Insights queries

Open CloudWatch, Logs Insights, `/driveeasy/demo/api`.

**Recent 5xx:**

```text
fields @timestamp, request_id, method, path, status_code, duration_ms
| filter status_code >= 500
| sort @timestamp desc
| limit 50
```

**Slow requests:**

```text
fields @timestamp, request_id, method, path, status_code, duration_ms
| filter duration_ms > 500
| sort duration_ms desc
| limit 50
```

**Booking outcomes:**

```text
fields @timestamp, request_id, status_code, duration_ms
| filter path = "/api/v1/bookings" and method = "POST"
| stats count() as requests,
        sum(status_code = 201) as created,
        sum(status_code = 409) as conflicts,
        sum(status_code = 422) as invalid
  by bin(5m)
```

**One request by ID:**

```text
fields @timestamp, level, message, method, path, status_code, duration_ms
| filter request_id = "2e6f5f0c-6b1e-4a6f-8a4d-3f6a1c9b0e77"
| sort @timestamp asc
```

The last query turns a support ticket into a timeline.

## Cost model

Prices move. This is an order-of-magnitude estimate, not a quote.

| Service | Configuration | Approx. monthly |
|---|---|---|
| NAT Gateway | 1 gateway, 10 GB processed | $33 |
| Application Load Balancer | 1 ALB, minimal LCU | $18 |
| EC2 | 1 × t3.micro, 730 hours | $8 |
| EBS | 20 GB gp3 | $2 |
| RDS | db.t4g.micro, 20 GB gp3, single-AZ | $14 |
| S3 | 4 buckets, a few GB, requests | $2 |
| CloudFront | low traffic, a few GB | $2 |
| WAF | 1 web ACL + 3 managed rule groups + requests | $6 |
| CloudWatch | logs, 7 alarms, dashboard | $3 |
| Secrets Manager | 2 secrets | $1 |
| Route 53 | 1 hosted zone | $1 |
| **Total** | | **about $90/month** |

The NAT Gateway and ALB dominate, and both charge hourly whether the app is used or not. An afternoon lab is cheap; a forgotten month is not.

| Change | Effect |
|---|---|
| `single_nat_gateway = false` | +$33/month |
| `db_multi_az = true` | roughly doubles the RDS line |
| `app_instance_type = "t3.small"` | +$8/month per instance |
| `app_desired_capacity = 2` | +$8/month plus ALB LCU |
| Flow logs (if you add them) | +CloudWatch ingestion/storage |
| WAF logging enabled | +CloudWatch or S3 |
| Data transfer out | grows with traffic; CloudFront helps |

A new AWS account may cover some EC2, S3, and RDS usage for 12 months. It does not meaningfully cover the NAT Gateway, ALB, or WAF. Check the Free Tier page before assuming a lab is free.

## Budget

Terraform creates an AWS Budget by default:

```hcl
monthly_budget_usd = 100
alert_email        = "you@example.com"
```

The budget sends two notifications:

- **Actual > 80%** of the monthly limit.
- **Forecasted > 100%** of the monthly limit.

Budgets are account-wide, not stack-scoped. In a fresh learning account, the demo is the only thing running, so the number is meaningful. In a shared account, delete the `aws_budgets_budget.monthly` block and rely on the central budget.

> **A budget is not a hard stop.** AWS Budgets notify; they do not stop resources by default. You can attach a budget action to stop or terminate resources, but that is a blunt instrument and can break other workloads. The reliable cost control is teardown.

# Part 9 — Terraform, CI/CD, and the end of console clicking

The infrastructure is **one root module, split by concern**:

```text
infra/
  bootstrap/            state bucket + lock table, with its own local state
  versions.tf           Terraform and provider pins
  providers.tf          AWS connections and default tags
  variables.tf          every input, grouped by concern
  locals.tf             names, tags, ports, CORS origins
  network.tf            VPC, subnets, IGW, NAT, routes, S3 endpoint
  security_groups.tf    3 groups and 10 traffic rules
  storage.tf            3 private buckets and their guardrails
  database.tf           RDS PostgreSQL, subnet group, secret
  compute.tf            IAM role, launch template, ASG, logs, scaling
  load_balancer.tf      ALB, target group, HTTP/HTTPS listeners
  cdn.tf                web bucket, OAC, CloudFront, placeholder
  dns.tf                ACM certificates, validation records, aliases
  waf.tf                web ACL, managed rules, rate limit, association
  observability.tf      SNS, 7 alarms, dashboard, budget
  github_oidc.tf        OIDC provider and deploy role
  outputs.tf            URLs, bucket names, role ARN
  user_data.sh.tftpl    the EC2 boot script
```

A Terraform module is a reusable folder with its own inputs and outputs. This
project deliberately uses one root, because **modules hide the dependency
graph while you are still learning the graph.** With modules, answering "why
does the ALB have this security group?" means following an input through two
module boundaries. With one root, it is one line:

```hcl
security_groups = [aws_security_group.alb.id]
```

Modules are the right tool when you need a second environment, share a network
with another team, or split a file that has outgrown review. They are the
wrong tool before you can explain the graph.

The root is the only place that knows the project and environment names:

```hcl
locals {
  name = "${var.project}-${var.environment}"
  tags = {
    Project     = "DriveEasy"
    Environment = var.environment
    ManagedBy   = "Terraform"
    Owner       = var.owner
    Repository  = var.github_repo
  }
}
```

Every resource name and tag derives from `local.name`; `providers.tf` applies
the tags through `default_tags`. Change `environment` and the prefix and
bucket names follow; the backend key is a separate choice.

## Remote state

Local state is fine for a solo experiment and dangerous for a team. Two applies can overwrite each other, and the state file contains the database password. The bootstrap stack creates:

- An S3 bucket with versioning, encryption, public access blocked, and a policy that denies insecure transport.
- A DynamoDB table with a `LockID` hash key for state locking.

```bash
cd infra/bootstrap
terraform init
terraform apply \
  -var state_bucket_name=driveeasy-terraform-state-<unique-suffix> \
  -var lock_table_name=driveeasy-terraform-locks
```

Then:

```bash
cd ..                     # back to infra/
cp backend.tf.example backend.tf
# edit bucket and table
terraform init -migrate-state
```

`backend.tf` is intentionally git-ignored. The bucket name contains an account ID or a unique suffix, and hard-coding it in the repository would make the repo environment-specific. The CI workflow writes the backend file from repository variables at runtime.

> **State is a secret.** The state contains `random_password.db.result` and the secret version. Restrict the bucket to the Terraform role, enable versioning, and do not paste state into a ticket. If state leaks, rotate the database password and the JWT secret.

S3 alone does not prevent two `terraform apply` runs from racing. The lock table makes the second run wait or fail. With GitHub Actions, two workflows can start at once; the `concurrency` group in the workflow is a second layer of protection.

## Plan, apply, destroy

```bash
cd infra
terraform init
terraform fmt -check -recursive .
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Read the plan before applying. The resource count is roughly **100**, depending on optional features. The first apply takes 15–25 minutes because RDS, CloudFront, and the ALB are slow to create. A plan that wants to replace RDS or CloudFront is a warning sign; read the reason before approving.

Useful outputs after apply:

```bash
terraform output app_url
terraform output api_url
terraform output alb_dns_name
terraform output database_endpoint
terraform output database_secret_arn
terraform output autoscaling_group_name
terraform output artifacts_bucket_name
terraform output web_bucket_name
terraform output cloudwatch_dashboard_name
terraform output github_deploy_role_arn
```

Destroy is the reverse, with two caveats:

1. The S3 buckets are versioned. Old versions and delete markers block deletion. Empty every version first; the teardown guide has the loop.
2. RDS with `db_deletion_protection = true` or `db_skip_final_snapshot = false` will stop the destroy. Decide deliberately which protection you want.

## CI: three jobs

`.github/workflows/ci.yml` runs on every push to `main` and every pull request:

| Job | What it does |
|---|---|
| `api` | Starts Postgres + object storage, installs the API, lints, runs 47 tests |
| `web` | `npm ci`, typecheck, production build |
| `e2e` | Starts the full stack, seeds data, runs 4 Playwright journeys |

The e2e job depends on `api`, so a broken backend does not waste time on the browser. Playwright installs Chrome with `--with-deps`; the config uses the `chrome` channel. On failure, the report and traces are uploaded as an artifact.

The CI does not touch AWS. It proves the application and the database guarantee. Infrastructure validation is a separate workflow.

## Terraform workflow

`.github/workflows/terraform.yml` has two jobs:

- **validate** on pull requests: `terraform fmt -check`, `terraform init -backend=false`, `terraform validate`.
- **plan/apply** on manual dispatch: assumes the Terraform role with OIDC, writes `backend.tf` from repository variables, runs `terraform init`, then plan or apply.

The manual gate is deliberate. A pull request should not be able to apply infrastructure just by changing a `.tf` file. The `production` environment can require reviewers.

Required repository configuration:

| Kind | Name | Value |
|---|---|---|
| Secret | `AWS_TERRAFORM_ROLE_ARN` | A role that can manage the stack and the state bucket |
| Variable | `TF_STATE_BUCKET` | Bootstrap output |
| Variable | `TF_LOCK_TABLE` | Bootstrap output |

The role needs more than the deploy role: it creates VPCs, RDS, IAM, CloudFront, and WAF. Scope it to the account and the resources this stack owns. A separate AWS account for the demo is the cleanest boundary.

## Deploy workflow

`.github/workflows/deploy.yml` is manual (`workflow_dispatch`) and runs in the `production` environment:

1. Checkout, Node 22.
2. Assume `AWS_DEPLOY_ROLE_ARN` via OIDC.
3. `deploy/deploy_api.sh` builds the tarball, uploads `releases/<version>` and `releases/latest`, and starts an instance refresh.
4. `deploy/deploy_web.sh` builds the SPA, syncs hashed assets, uploads `index.html` with `no-cache`, and invalidates CloudFront.

Repository configuration:

| Kind | Name | Value |
|---|---|---|
| Secret | `AWS_DEPLOY_ROLE_ARN` | `terraform output github_deploy_role_arn` |
| Variable | `AWS_REGION` | `us-east-1` |
| Variable | `ARTIFACTS_BUCKET` | Terraform output |
| Variable | `ASG_NAME` | Terraform output |
| Variable | `WEB_BUCKET` | Terraform output |
| Variable | `CLOUDFRONT_DISTRIBUTION_ID` | Distribution ID |
| Variable | `API_BASE_URL` | `https://api.example.com` |

No AWS access keys are stored in GitHub. The role's trust policy is pinned to `repo:<owner>/<repo>:ref:refs/heads/main`, so a pull request from a fork cannot assume it.

## Lab: a plan you can explain

1. Set `domain_name = ""` and `github_repo = ""` so the optional DNS and CI
   paths are skipped.
2. Run `terraform plan -out=tfplan`.
3. Count the planned resources by type:

```bash
terraform show -json tfplan \
  | jq -r '.resource_changes[].address' \
  | sed 's/\[.*//' | cut -d. -f1 | sort | uniq -c | sort -rn
```

4. Pick three resources and explain why each exists:
   - `aws_nat_gateway.this[0]` — egress for private subnets.
   - `aws_db_instance.this` — the booking database.
   - `aws_cloudfront_origin_access_control.web` — lets CloudFront read a private bucket.
5. Change `single_nat_gateway` to `false` and run `terraform plan` again. You should see one new NAT Gateway, one new EIP, and one new route table. That is the cost/availability trade-off made visible.

A stronger exercise: pick any address from the plan and write the chain of
references that produced it. If you can do that for `aws_db_instance.this`,
you understand the network, security groups, and secrets well enough to
operate the stack. The full file map is in `infra/README.md`.

# Part 10 — Deployment day, failure labs, and teardown

This is the sequence for a first deployment. It assumes an AWS account, a terminal, Terraform 1.9+, and a domain for the full browser experience.

## Before you start

- **Use a dedicated account or a sandbox.** The stack creates IAM roles, a VPC, RDS, CloudFront, and WAF.
- **Set a budget.** Even a demo can cost $90/month if forgotten.
- **Pick a Region.** `us-east-1` is used in the examples. CloudFront certificates always live in `us-east-1`, even if the workload runs elsewhere.
- **Decide on a domain.** Without one, the API is HTTP-only and the HTTPS SPA is blocked by mixed-content rules. Use a domain for the full UI; use `curl` for API-only smoke tests.

## Step 1: Bootstrap state

```bash
cd infra/bootstrap
terraform init
terraform apply \
  -var state_bucket_name=driveeasy-terraform-state-<unique-suffix> \
  -var lock_table_name=driveeasy-terraform-locks
```

Copy the output bucket and table names into `infra/backend.tf`.

## Step 2: Configure the environment

```bash
cd ..                      # back to infra/
cp terraform.tfvars.example terraform.tfvars
```

Edit:

```hcl
owner       = "your-name"
alert_email = "you@example.com"
domain_name = ""            # or your domain
github_repo = "owner/repo"  # optional, for OIDC
```

Leave `single_nat_gateway = true`, `db_multi_az = false`, and `app_desired_capacity = 1` for the cheapest first run.

## Step 3: Plan and apply

```bash
terraform init -migrate-state
terraform fmt -check -recursive .
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Expected: roughly 100 resources, 15–25 minutes. The RDS instance, CloudFront distribution, and ALB are the slow ones. The ASG deliberately does not wait for healthy targets on this first apply: the release tarball does not exist yet.

If the apply fails:

- **`InvalidClientTokenId`** — credentials expired. Re-authenticate.
- **`BucketAlreadyExists`** — the S3 name is globally taken. Change the prefix.
- **ACM validation stuck** — check the Route 53 records and the hosted zone ID.
- **RDS subnet group error** — you need two data subnets in two AZs.

Read the error before changing the Terraform. Most first-apply failures are credentials, naming, or a missing prerequisite, not a logic bug in the configuration.

## Step 4: Publish the first release

The launch template expects an API tarball in S3 and the SPA in the web bucket.

```bash
export ARTIFACTS_BUCKET=$(terraform output -raw artifacts_bucket_name)
export ASG_NAME=$(terraform output -raw autoscaling_group_name)
export WEB_BUCKET=$(terraform output -raw web_bucket_name)
export DISTRIBUTION_ID=$(terraform output -raw cloudfront_distribution_id)
export API_BASE_URL=$(terraform output -raw api_url)

../deploy/deploy_api.sh
../deploy/deploy_web.sh
```

`deploy_api.sh` builds the release, uploads it, and starts an instance refresh. `deploy_web.sh` builds the SPA, syncs hashed assets with a one-year cache, uploads `index.html` with `no-cache`, and invalidates CloudFront.

The first API instance bootstraps from the tarball. If the target never becomes healthy, read `/var/log/driveeasy-bootstrap.log` via SSM. The usual causes are a missing S3 permission, a secret ARN typo, or a migration failure.

## Step 5: Smoke test

```bash
curl -s "$(terraform output -raw api_url)/health" | jq
curl -s "$(terraform output -raw api_url)/ready" | jq
curl -s "$(terraform output -raw api_url)/api/v1/cars" | jq '.total'
```

Expected:

```json
{"status": "ok", "version": "0.1.0", "commit": "dev", "environment": "demo"}
{"status": "ready", "checks": {"database": "ok", "storage": "ok"}}
12
```

Open the app URL, sign in as the seeded customer, and make a booking. If the seed did not run in AWS, create a user through `/auth/register` and add cars through the admin API, or run the seed against RDS from an app instance.

## Step 6: DNS and HTTPS

If `domain_name` is set:

- Terraform creates the ACM certificates and validation records.
- `app.example.com` points to CloudFront.
- `api.example.com` points to the ALB.
- The ALB redirects HTTP to HTTPS.

If the certificate is still validating, wait. ACM DNS validation can take a few minutes to an hour. Do not delete and recreate the certificate; that resets the clock.

## Step 7: Run the failure labs

The ten labs are in chapter 12. The short version:

| Lab | What you break | Expected |
|---|---|---|
| Double booking | 50 parallel requests | 1 success, 49 conflicts |
| Maintenance overlap | Block a car over a booking | `409`, no overlap |
| Idempotent retry | Replay the same key | Same booking |
| Expired hold | Wait out the hold | Car returns to search |
| Instance loss | Terminate an instance | ALB routes to survivor, ASG replaces |
| Database failover | Reboot RDS with Multi-AZ | Brief errors, automatic recovery |
| Document access | Request another user's document | `404` |
| WAF burst | Send rapid requests | `403` at the edge |
| Controlled 500 | Block the DB port on one instance | `500` with a request ID |
| Backup restore | Restore a snapshot | History intact |

The first four are application/database properties, the next four infrastructure, the last two operations.

## Step 8: Teardown

Before `terraform destroy`:

1. **Snapshot the database** if you need the data.
2. **Empty the versioned buckets.** `aws s3 rm --recursive` is not enough; it leaves non-current versions and delete markers.

```bash
for bucket in \
  "$(terraform output -raw web_bucket_name)" \
  "$(terraform output -raw media_bucket_name)" \
  "$(terraform output -raw documents_bucket_name)" \
  "$(terraform output -raw artifacts_bucket_name)"; do
  aws s3api list-object-versions --bucket "$bucket" --output json \
    | jq -r '(.Versions[]?, .DeleteMarkers[]?) | "\(.Key)\t\(.VersionId)"' \
    | while IFS=$'\t' read -r key version; do
        [ -n "$key" ] || continue
        aws s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version" >/dev/null
      done
done
```

3. Destroy:

```bash
terraform destroy
```

4. Destroy the bootstrap stack only if you are done with the project:

```bash
cd bootstrap
terraform destroy
```

5. Check for leftovers: NAT Gateways, EIPs, RDS snapshots, CloudWatch log groups, and the Route 53 hosted zone. The hosted zone is the classic forgotten $0.50/month.

## The lesson

AWS is not a list of services. It is a set of boundaries: network boundaries, identity boundaries, failure boundaries, and cost boundaries. A good architecture makes each boundary visible and gives it a job.

DriveEasy has one job that matters more than the rest: **do not double-book the car.** That job lives in PostgreSQL, in one constraint, on one table. Everything else — the VPC, the ALB, the Auto Scaling group, the private buckets, the WAF, the alarms, the Terraform, the pipeline — exists to let that guarantee run safely, observably, and cheaply.

If you remember one thing from this article, make it this:

> Put the invariant where the data lives. Then build the cloud around it.

The repository, chapters, diagrams, labs, and teardown guide are there to break and understand. Start locally. Deploy once. Run the failure labs. Destroy it. Then do it again with a change you disagree with, and see what the system tells you.

---

## Resources

- **Repository:** app, infrastructure, tests, and docs.
- **Docs:** twelve chapters, ten diagrams, API reference, costs, troubleshooting, and teardown.
- **Article source:** `article/aws-from-zero-to-production.md`.
- **Screenshots:** `docs/assets/screenshots/`.

## Tags

AWS, Terraform, PostgreSQL, FastAPI, Cloud Architecture, DevOps, Learning, Car Rental, S3, CloudFront.

---

*If you build this, break it on purpose. The labs are the point.*
