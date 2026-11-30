# 12 · Failure labs

!!! abstract "Chapter goals"
    Break the system in controlled ways, predict the result before you run the drill, and explain what recovered and what did not.

These labs are the reason the project exists. A diagram is a hypothesis; a failure is evidence. Run them in order, write down your prediction first, and compare it with what happened.

!!! warning "Run these against your own demo stack"
    Several labs terminate instances, force a database failover, or generate traffic that looks like an attack. Do not run them against a shared account or a production environment. Keep the budget alarm on, and destroy the stack when you finish.

---

## Lab 1 — Fifty concurrent bookings

**Question:** Can two requests book the same car for overlapping dates?

**Setup:** Local stack, seeded data, a customer token, a car ID, and a date range with no existing block.

**Procedure:**

```bash
.venv/bin/pytest tests/test_concurrency.py::test_fifty_concurrent_bookings_create_exactly_one -v
```

Or use a small script that starts 50 threads against `POST /api/v1/bookings` with the same car and dates.

**Prediction:** Exactly one `201`, forty-nine `409`.

**Expected output:**

```
1 passed
```

The test asserts:

```python
assert statuses.count(201) == 1
assert statuses.count(409) == 49
```

**Why:** The exclusion constraint serialises conflicting index inserts. The first transaction commits; the other 49 receive SQLSTATE `23P01`, which the API maps to `car_unavailable`.

**What to inspect:** `select count(*) from car_blocks where car_id = '...' and period && daterange(...)` should return 1. `select count(*) from bookings where car_id = '...'` should also return 1 for that window.

**If it fails:** Check that the migration ran and the constraint exists. A missing `btree_gist` extension or a dropped constraint turns this into a double-booking test that "passes" for the wrong reason.

---

## Lab 2 — Maintenance overlaps a booking

**Question:** Does the same constraint protect maintenance windows?

**Setup:** A confirmed booking for car X, 10–13 December.

**Procedure:**

```bash
curl -X POST "https://api.example.com/api/v1/admin/cars/<car-id>/maintenance" \
  -H "Authorization: Bearer <admin-token>" \
  -H "Content-Type: application/json" \
  -d '{"start_date":"2026-12-12","end_date":"2026-12-14","reason":"Brake service"}'
```

**Prediction:** `409`, no new row.

**Expected output:**

```json
{
  "error": {
    "code": "conflict",
    "message": "The car already has a booking or maintenance block in that window",
    "request_id": "..."
  }
}
```

**Why:** `car_blocks` stores both kinds. The exclusion constraint does not care whether the row is a booking or maintenance; it only cares about `car_id` and `period`.

**Follow-up:** Try 13–15 December. It should succeed, because the ranges touch at the boundary but do not overlap. That is the half-open interval rule in action.

---

## Lab 3 — Idempotent retry

**Question:** Does a retry create a second booking?

**Setup:** A customer token and a fresh `Idempotency-Key`.

**Procedure:**

```bash
KEY=$(uuidgen)
for i in $(seq 1 20); do
  curl -s -o /tmp/out-$i.json -w "%{http_code}\n" \
    -X POST "https://api.example.com/api/v1/bookings" \
    -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -H "Idempotency-Key: $KEY" \
    -d '{"car_id":"...","pickup_location_id":"...","dropoff_location_id":"...","start_date":"2026-12-20","end_date":"2026-12-22","extras":{}}' &
done
wait
```

**Prediction:** All requests point at the same booking ID. Some return `200` with `Idempotent-Replay: true`; one returns `201`.

**Expected output:**

```bash
jq -r '.id' /tmp/out-*.json | sort -u | wc -l
# 1
```

**Why:** `UNIQUE (customer_id, idempotency_key)` lets one insert win. The losers catch `23505`, look up the winner, and return it. The key is scoped to the customer, so two customers can use the same key without interfering.

**What it does not prove:** Idempotency does not prevent a *different* request for the same dates from conflicting. That is Lab 1's job.

---

## Lab 4 — Expired hold

**Question:** Does an abandoned hold release the car?

**Setup:** Set `BOOKING_HOLD_MINUTES=1` in `.env` and restart the API. Create a hold but do not confirm it.

**Procedure:**

1. Create the hold. Note the `expires_at` value.
2. Wait 70 seconds.
3. Search for the same car and dates.
4. Try to confirm the expired hold.

**Prediction:** The car reappears in search. Confirmation returns `409` with "This hold has expired."

**Expected output:**

```json
{
  "error": {
    "code": "conflict",
    "message": "This hold has expired. Please start a new booking."
  }
}
```

**Why:** The expiry worker sweeps pending bookings whose `expires_at` has passed, deletes the block, marks the booking `expired`, and marks the payment `failed`. Confirmation also checks the clock, so a late request cannot revive the hold even if the worker is down.

**What to inspect:** The `booking_history` row for the expiry, and the absence of a `car_blocks` row.

---

## Lab 5 — Instance loss

**Question:** What happens when an API instance disappears?

**Setup:** A deployed stack with `app_desired_capacity = 2` for a no-downtime result, or `1` to see the gap.

**Procedure:**

```bash
ASG=$(terraform output -raw autoscaling_group_name)
INSTANCE=$(aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$ASG" \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)

aws ec2 terminate-instances --instance-ids "$INSTANCE"

watch -n 5 "aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names '$ASG' \
  --query 'AutoScalingGroups[0].Instances[].[InstanceId,LifecycleState,HealthStatus]' \
  --output table"
```

**Prediction with 2 instances:** The ALB removes the terminated target; the survivor keeps serving; the ASG launches a replacement; capacity returns to 2. Users see no error.

**Prediction with 1 instance:** A short window of `503` from the ALB while the replacement boots. The ASG launches it, user data downloads the release, runs migrations, starts uvicorn, and the target becomes healthy.

**Expected sequence:**

```
terminated → target deregistered → replacement launched → bootstrap → healthy → in service
```

**Why:** The ALB health check and the ASG's `health_check_type = "ELB"` are doing different jobs. The ALB stops routing; the ASG replaces.

**What to inspect:** `/var/log/driveeasy-bootstrap.log` on the replacement via SSM. You should see the S3 download, secret fetch, pip install, migration, and `systemctl start`.

---

## Lab 6 — RDS failover

**Question:** Does the API recover from a database failover?

**Setup:** `db_multi_az = true`, applied. This costs roughly double the single-AZ RDS line and takes 10–20 minutes to apply.

**Procedure:**

```bash
DB=$(terraform output -raw database_endpoint | cut -d. -f1)

aws rds reboot-db-instance \
  --db-instance-identifier "$DB" \
  --force-failover

watch -n 10 "aws rds describe-db-instances \
  --db-instance-identifier '$DB' \
  --query 'DBInstances[0].[DBInstanceStatus,AvailabilityZone]' \
  --output table"
```

**Prediction:** Status moves through `rebooting` to `available`; the AZ changes; the endpoint hostname stays the same; the API sees a brief burst of connection errors, then recovers. `/health` stays green because it does not touch the database. `/ready` returns `503` during the gap.

**Expected output:** A handful of `OperationalError` or `connection refused` lines in the API log, followed by normal requests. No data loss.

**Why:** Multi-AZ uses synchronous replication to a standby. RDS updates the DNS record to the new primary. Clients that cache DNS longer than the TTL may need a restart.

**What this teaches:** Liveness and readiness are different. If the ALB health check used `/ready`, every instance would be marked unhealthy during the failover and the ASG would replace the whole fleet.

---

## Lab 7 — Document access

**Question:** Can customer A read customer B's document?

**Setup:** Two customer accounts, each with a booking and an uploaded document.

**Procedure:**

```bash
# As customer A, request customer B's document
curl -i "https://api.example.com/api/v1/bookings/<B-booking-id>/documents/<B-doc-id>/download" \
  -H "Authorization: Bearer $A_TOKEN"
```

**Prediction:** `404`, not `403`.

**Expected output:**

```json
{
  "error": {
    "code": "not_found",
    "message": "Booking not found"
  }
}
```

**Why:** The service looks up the booking scoped to the current user. If it is not theirs, it raises `NotFoundError`. The response does not confirm that the booking or document exists.

**Follow-up:** Sign in as staff and request the same URL. It should return a presigned download URL. Staff see all bookings by design.

**What this teaches:** Authorization is enforced in the service layer, not just the route. A new route that calls `get_booking` inherits the check.

---

## Lab 8 — WAF burst

**Question:** Does the edge stop a flood before it reaches the app?

**Setup:** A deployed stack with the WAF association. The default limit is 2,000 requests per 5 minutes per IP.

**Procedure:**

```bash
for i in $(seq 1 2500); do
  curl -s -o /dev/null -w "%{http_code}\n" "http://<alb-dns>/health" &
  if (( i % 50 == 0 )); then wait; fi
done | sort | uniq -c
```

**Prediction:** Most requests `200`, then a growing share of `403`. The ALB target health stays green; the app logs show no corresponding requests for the blocked ones.

**Expected output:**

```
   1980 200
    520 403
```

The exact split depends on timing and the five-minute window.

**Why:** The rate-based rule counts requests per IP and blocks above the limit. The managed rule groups may also block some requests depending on headers and payload.

**What to inspect:** WAF sampled requests, terminating rule `RateLimitPerIp`. Wait five minutes and retry; the block clears.

---

## Lab 9 — Controlled 500

**Question:** What does a dependency failure look like in logs, metrics, and alarms?

**Setup:** A deployed stack with one instance, SSM access, and the target-5xx alarm enabled.

**Procedure:**

1. Open a Session Manager shell:

```bash
aws ssm start-session --target <instance-id>
```

2. Block the app's outbound PostgreSQL traffic for a few minutes:

```bash
sudo iptables -A OUTPUT -p tcp --dport 5432 -j REJECT
```

3. Send a request that needs the database:

```bash
curl -i https://api.example.com/api/v1/cars
```

4. Remove the rule:

```bash
sudo iptables -D OUTPUT -p tcp --dport 5432 -j REJECT
```

**Prediction:** The request returns `500` with `internal_error` and a request ID. The log has a stack trace and the same request ID. The target-5xx alarm fires after the threshold. `/health` stays `200`; `/ready` returns `503`.

**Expected output:**

```json
{
  "error": {
    "code": "internal_error",
    "message": "An unexpected error occurred",
    "request_id": "9f1c..."
  }
}
```

**Why:** The API does not expose exception details to the client. The request ID is the bridge to the log. The ALB keeps the instance in service because liveness is still green, which is correct: a database outage should not trigger a replacement storm.

**Cleanup:** Make sure the iptables rule is removed. If you lose the session, reboot the instance or replace it.

---

## Lab 10 — Backup restore

**Question:** Can you restore the database and prove the booking history survived?

**Setup:** A deployed stack with automated backups, and a confirmed booking with a document and a history entry.

**Procedure:**

1. Create a manual snapshot:

```bash
aws rds create-db-snapshot \
  --db-instance-identifier <identifier> \
  --db-snapshot-identifier "driveeasy-manual-$(date +%s)"
```

2. Wait for `available`:

```bash
aws rds describe-db-snapshots \
  --db-snapshot-identifier <snapshot-id> \
  --query 'DBSnapshots[0].Status'
```

3. Restore to a new instance in the same subnet group and security group:

```bash
aws rds restore-db-instance-from-db-snapshot \
  --db-instance-identifier driveeasy-restore-test \
  --db-snapshot-identifier <snapshot-id> \
  --db-instance-class db.t4g.micro \
  --db-subnet-group-name <subnet-group> \
  --vpc-security-group-ids <db-sg>
```

4. Point a scratch API at the restored endpoint (or query it from an app instance with `psql`).

5. Verify:

```sql
select count(*) from bookings;
select count(*) from car_blocks;
select count(*) from booking_history;
select conname from pg_constraint where conname = 'car_blocks_no_overlap';
```

**Prediction:** The counts match the source at snapshot time, and the exclusion constraint is present. The schema came back with the data because the snapshot is a physical copy.

**Why:** A backup you have never restored is a hope. The restore also proves that the constraint, the extension, and the indexes are part of the backup, not something a migration recreates later.

**Cleanup:** Delete the restored instance. It is not managed by Terraform, so `terraform destroy` will not remove it.

---

## The scorecard

| Lab | What it proves | Recovery |
|---|---|---|
| 1 | The database prevents double booking | Automatic; one winner |
| 2 | Maintenance and bookings share one rule | Automatic; `409` |
| 3 | Retries do not duplicate | Automatic; replay |
| 4 | Holds are temporary | Worker + confirmation check |
| 5 | The ASG replaces instances | Automatic; 1–3 minutes |
| 6 | Multi-AZ survives a database failure | Automatic; DNS update |
| 7 | Ownership is enforced | `404` |
| 8 | The edge absorbs a flood | Automatic; five-minute window |
| 9 | Failures are observable | Manual fix; alarm |
| 10 | Backups are real | Manual restore |

The first four are application and database properties. The next four are infrastructure properties. The last two are operational properties. A production system needs all three.

---

## What these labs do not cover

- **Region failure.** The stack is single-region. A regional outage needs a second region, replicated data, and Route 53 failover.
- **Data corruption.** A logical mistake (a bad migration, a deleted row) is not fixed by a Multi-AZ standby; it needs point-in-time recovery to a moment before the mistake.
- **Credential compromise.** Rotate the secret, invalidate tokens, and audit CloudTrail.
- **Supply chain.** Pin dependencies, scan images, and review lockfiles.
- **Payment failure.** The mock provider always authorizes. A real integration needs idempotent capture, webhooks, and reconciliation.

Those are the next lessons, not gaps in this one.

---

## Check yourself

??? question "Why does Lab 1 expect 49 conflicts rather than 49 errors of different kinds?"
    All 49 losers hit the same exclusion constraint on the same car and overlapping dates. The API maps that SQLSTATE to one error code, so the responses are consistent. A different error would mean a different failure (validation, auth, or a bug).

??? question "Why does Lab 5 behave differently with one instance and two?"
    With two, the survivor serves traffic while the replacement boots. With one, there is no survivor, so the ALB has no healthy target until the replacement passes health checks. Redundancy is what removes the gap.

??? question "Why does `/health` stay green during the database failover?"
    It does not check the database. That is intentional: a shared dependency failure should not cause the ASG to replace every instance. `/ready` reports the dependency failure separately.

??? question "Why is a restored RDS instance not removed by `terraform destroy`?"
    It was created imperatively with the AWS CLI, so it is not in Terraform state. Anything created outside Terraform must be cleaned up outside Terraform.

??? question "Which lab would you run before changing the booking transaction?"
    Lab 1, every time. It is the regression test for the core guarantee. Run it locally before the change and against the deployed stack after.

---

That is the end of the guided curriculum. The reference pages cover the API, costs, troubleshooting, and teardown. The article ties the chapters into one narrative.

Next: [API reference](../reference/api.md)
