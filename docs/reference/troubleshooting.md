# Troubleshooting

Symptom → likely cause → fix. Start with the layer closest to the failure: local process, then API, then AWS resource, then edge.

---

## Local development

| Symptom | Likely cause | Fix |
|---|---|---|
| `port 5432 is already allocated` | Another Postgres is running | Stop it, or change the port in `docker-compose.yml` and `DATABASE_URL` |
| `port 8333 is already allocated` | Another S3-compatible service is running | Change the port and `S3_ENDPOINT_URL` |
| `relation "car_blocks" does not exist` | Migrations not run | `make migrate` |
| `function btree_gist ... does not exist` | Extension missing | The migration creates it; check the DB user can create extensions |
| `EmailStr` rejects an address | Pydantic email validation | Use a domain such as `@example.com`; `.local` is rejected |
| Seed creates 0 cars | Data already exists | Expected; the seed is idempotent |
| `/ready` returns 503 | Postgres or a bucket is down | `docker compose ps`; check the API log |
| `make up` hangs waiting for Postgres | Container failed to start | `docker compose logs db`; check disk space |
| `npm run dev` shows a proxy error | API not running on 8000 | `make api` |
| Playwright cannot find Chrome | Channel not installed | Install Google Chrome, or switch to `chromium` and run `npx playwright install chromium` |
| Tests fail with `database "driveeasy_test" does not exist` | Init script not applied | `make reset` or create the DB manually |
| `ruff` fails on import order | New imports | `make fmt` then re-run |

### Reset the local stack

```bash
make reset
```

This removes the volumes, recreates the database, runs migrations, and seeds. It deletes local data. Use it when the schema is in a confusing state.

### Check the API directly

```bash
curl -s http://localhost:8000/health | jq
curl -s http://localhost:8000/ready | jq
curl -s http://localhost:8000/openapi.json | jq '.info'
```

If `/health` works and `/ready` fails, the app process is fine and a dependency is not.

---

## Authentication

| Symptom | Likely cause | Fix |
|---|---|---|
| `401 Authentication required` | Missing `Authorization` header | Send `Bearer <token>` |
| `401 Invalid or expired token` | Token expired or secret changed | Log in again |
| `403 Forbidden` on admin route | User is not staff/admin | Use the seeded admin account |
| `404` on a booking you created | Wrong user, or wrong booking ID | Check ownership; staff see all |
| Login works locally, fails in AWS | `JWT_SECRET` differs between instances | Both instances read the same secret; check the app secret ARN |

A token signed with one secret is invalid on an instance with another. The secret comes from Secrets Manager at boot; if you rotate it, all existing tokens are invalid. That is expected.

---

## Bookings

| Symptom | Likely cause | Fix |
|---|---|---|
| `409 car_unavailable` | The dates overlap a booking or maintenance | Choose other dates; inspect `car_blocks` |
| `409 This hold has expired` | More than 15 minutes passed | Create a new hold |
| `409 Only a pending hold can be confirmed` | Already confirmed or cancelled | Refresh the booking |
| `409 Use the cancel endpoint` | PATCH tried to set `cancelled` | Call `/cancel` |
| `409 A completed booking cannot be cancelled` | Trip already completed | No fix; it is a terminal state |
| `422 end_date must be after start_date` | Reversed or equal dates | Fix the dates |
| Duplicate booking on retry | Client did not send `Idempotency-Key` | Send a stable key per intent |
| Car appears available but booking fails | A race with another customer | Expected; the constraint is the source of truth |

### Inspect the blocks

```sql
select b.period, b.kind, bk.reference, bk.status
from car_blocks b
left join bookings bk on bk.id = b.booking_id
where b.car_id = '<car-id>'
order by b.period;
```

If a block exists without a booking, that is a bug; the transaction should make it impossible. Check the migration and the create path.

---

## Documents and uploads

| Symptom | Likely cause | Fix |
|---|---|---|
| `403` on direct S3 POST | Expired presign, wrong fields, or CORS | Re-presign; send every field; add the origin to CORS |
| `403 SignatureDoesNotMatch` | Clock skew or modified policy | Sync the clock; do not alter the fields |
| `CORS error` in the browser | Origin not in the bucket CORS list | Add the exact scheme + host |
| `404` on confirm | Object was not uploaded, or wrong key | Check the S3 key and the bucket |
| `422 Unsupported document type` | Content type not allowed | Use PDF, JPEG, or PNG |
| `422` size limit | File too large | Documents max 10 MB; images max 8 MB |
| Download URL expires immediately | Clock skew or reused old URL | Request a new URL |
| Document stuck `pending` | Confirm never called | Call confirm; check the browser network tab |

The presigned POST fields must be sent **before** the file part in the multipart body. A client that appends the file first gets a `403`.

---

## Deployment and Terraform

| Symptom | Likely cause | Fix |
|---|---|---|
| `Error: No valid credential sources` | AWS credentials missing/expired | `aws sts get-caller-identity`; re-authenticate |
| `InvalidClientTokenId` | Bad or expired access key | Rotate credentials; use SSO |
| `BucketAlreadyExists` | S3 bucket name is globally taken | Change the project/environment prefix |
| `terraform init` cannot find backend | `backend.tf` missing | Copy `backend.tf.example`, or set CI variables |
| State lock stuck | A previous apply crashed | Inspect the DynamoDB lock item; remove only if no apply is running |
| `Error creating RDS: DBSubnetGroupDoesNotCoverEnoughAZs` | Fewer than two AZs | `availability_zone_count = 2` |
| `Error creating ALB: at least two subnets` | Same | Use two public subnets |
| CloudFront certificate error | Certificate not in `us-east-1` | The `dns` module uses the `us_east_1` provider alias |
| ACM validation stuck | Route 53 record not created or wrong zone | Check the validation records and the hosted zone ID |
| `terraform destroy` fails on a bucket | Versioned objects or delete markers | Empty all versions first (see teardown) |
| Destroy fails on RDS | Deletion protection or final snapshot | Set `db_deletion_protection = false`, `db_skip_final_snapshot = true` for the demo |
| Apply wants to replace RDS | A immutable field changed (identifier, storage type, etc.) | Read the plan; do not approve blindly |

### Check what Terraform thinks

```bash
terraform state list
terraform plan -detailed-exitcode
terraform output
```

`-detailed-exitcode` returns `0` for no changes, `2` for changes, `1` for an error. Useful in scripts.

---

## ALB and compute

| Symptom | Likely cause | Fix |
|---|---|---|
| `503 Service Temporarily Unavailable` | No healthy targets | Check target health, security groups, and `/health` |
| `502 Bad Gateway` | Target closed the connection | Check uvicorn logs; the process may have crashed |
| `504 Gateway Timeout` | Request exceeded the idle timeout | Check slow queries; raise the timeout only if justified |
| Target unhealthy immediately | Wrong port, path, or security group | Target group port 8000; `/health`; app SG from ALB SG |
| Instance boots but never healthy | User data failed | SSM in, read `/var/log/driveeasy-bootstrap.log` |
| New instance has old code | Launch template points at an old `artifact_version` | Set `latest` or the intended version; refresh |
| Instance refresh stuck | New instances fail health checks | Check the refresh status and the bootstrap log; cancel if needed |
| `Permission denied` reading S3 release | Instance role lacks `s3:GetObject` | Check the role policy and the bucket ARN |

### Find an instance and read the log

```bash
ASG=$(terraform output -raw autoscaling_group_name)
INSTANCE=$(aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$ASG" \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)

aws ssm start-session --target "$INSTANCE"
sudo tail -100 /var/log/driveeasy-bootstrap.log
sudo journalctl -u driveeasy -n 100 --no-pager
```

### Check target health

```bash
aws elbv2 describe-target-health \
  --target-group-arn <target-group-arn> \
  --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State,TargetHealth.Reason]' \
  --output table
```

---

## Database

| Symptom | Likely cause | Fix |
|---|---|---|
| `connection refused` from the app | SG rule missing, wrong port, RDS not ready | Check the db SG and the endpoint |
| `password authentication failed` | Secret out of sync with RDS | Verify the secret JSON and the RDS master password |
| `too many clients already` | Pool size × workers > `max_connections` | Lower the pool or use RDS Proxy |
| `could not translate host name` | DNS or VPC resolution | Check the RDS endpoint and the VPC DNS settings |
| `ssl off` / certificate error | URL missing `sslmode=require` | Add it to the secret URL |
| Slow booking queries | Missing index or lock contention | `EXPLAIN ANALYZE`; check `car_blocks` indexes |
| `23P01` in logs | Expected conflict, not a bug | The API maps it to `409` |
| Failover did not recover | Client DNS cache | Restart the app or reduce DNS caching |

### Connect from an app instance

```bash
sudo dnf install -y postgresql16
psql "host=<endpoint> port=5432 dbname=driveeasy user=driveeasy sslmode=require"
```

The password is in the secret. Do not paste it into a shell history on a shared host.

---

## CloudFront and SPA

| Symptom | Likely cause | Fix |
|---|---|---|
| `403 Access Denied` from CloudFront | OAC policy missing or wrong distribution ARN | Check the bucket policy condition |
| `404` on a client-side route | SPA error responses missing | Add 403/404 → `/index.html` with 200 |
| Old JS after deploy | `index.html` cached | `no-cache` on HTML; invalidate `/*` |
| `Mixed Content` errors | API called over HTTP from an HTTPS page | Use HTTPS for the API; set `VITE_API_BASE_URL` |
| CORS error after adding a domain | Origin not in the API or bucket CORS | Add the exact origin; redeploy |
| Blank page, console shows MIME error | Missing asset returned `index.html` | Check the asset path and the S3 sync |

### Check the distribution

```bash
aws cloudfront get-distribution --id <distribution-id> \
  --query 'Distribution.[Status,DomainName,DistributionConfig.DefaultRootObject]'
```

### Invalidate

```bash
aws cloudfront create-invalidation \
  --distribution-id <distribution-id> \
  --paths "/*"
```

Invalidations are not free forever; the first 1,000 paths per month are free, then charged. A `/*` invalidation counts as one path.

---

## WAF

| Symptom | Likely cause | Fix |
|---|---|---|
| `403` with no app log | WAF blocked the request | Check sampled requests and the terminating rule |
| Legitimate traffic blocked | Managed rule too aggressive or rate limit too low | Start in count mode; tune; raise the limit |
| Rate limit blocks a shared IP | NAT or corporate proxy | Use a higher limit or per-user keys |
| WAF changes not taking effect | Association missing or wrong ALB | Check `aws_wafv2_web_acl_association` |

WAF logs are not on by default. Enable logging to CloudWatch or S3 before debugging a block; otherwise you are guessing.

---

## GitHub Actions

| Symptom | Likely cause | Fix |
|---|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Trust policy `sub` mismatch | Match `repo:owner/name:ref:refs/heads/main` |
| `Credentials could not be loaded` | Missing `id-token: write` permission | Add it to the job |
| `terraform init` uses local state | Backend file not generated | Check `TF_STATE_BUCKET` and the write step |
| Deploy succeeds but old code runs | Instance refresh not waited for | Check the refresh status; wait or poll |
| Web deploy succeeds but old UI | CloudFront cache | Invalidate; check `index.html` cache headers |
| Playwright fails only in CI | Missing Chrome deps | `npx playwright install --with-deps chrome` |

---

## A debugging order that works

1. **Reproduce** with the smallest request: `curl`, not the UI.
2. **Check the response**: status, error code, request ID.
3. **Find the log line** by request ID.
4. **Check the dependency** the log points at (database, S3, secret).
5. **Check the last change**: deploy, migration, SG, secret, DNS.
6. **Fix the cause**, not the symptom. Do not disable the constraint to "unblock" a booking.
7. **Verify** with the same request and the relevant test.

The request ID is the fastest path from a user report to a log line. Use it.

---

## When to destroy and rebuild

Rebuild when:

- The Terraform state is corrupted beyond a safe repair.
- A lab changed a resource in a way the plan cannot reconcile.
- You are learning and the cost of debugging exceeds the cost of a redeploy.

Before destroying, export anything you need:

```bash
terraform output -json > /tmp/driveeasy-outputs.json
aws rds create-db-snapshot ...   # if you need the data
```

A demo stack should be disposable. Treat the repository, not the running environment, as the source of truth.

---

Next: [Teardown](teardown.md)
