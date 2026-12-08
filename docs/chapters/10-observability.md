# 10 · Observability and cost

!!! abstract "Chapter goals"
    Read the logs and metrics the stack emits, explain what each alarm means, write a Logs Insights query, and estimate the monthly bill.

---

## What "observable" means here

The stack gives you four feedback loops:

| Signal | Source | Where it goes |
|---|---|---|
| Request logs | FastAPI JSON formatter | `/var/log/driveeasy/api.log` → CloudWatch Logs |
| Metrics | ALB, EC2, RDS, WAF | CloudWatch metrics |
| Alarms | Terraform | SNS topic → email |
| Dashboard | Terraform | One CloudWatch dashboard |

There is no tracing, no Prometheus, and no third-party APM. For a demo, the goal is to make the request path legible without adding agents. The JSON log line is the primary debugging tool; the alarms are the smoke detector.

---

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

!!! note "Log level"
    The app logs at `INFO`. Set `DEBUG=true` locally for SQL echo; do not enable it in production, because SQLAlchemy can log parameter values.

---

## CloudWatch agent

The launch template installs the CloudWatch agent and writes a config that tails `/var/log/driveeasy/api.log` into the log group `/driveeasy/demo/api`. The agent uses the instance role, so there is no separate credential.

The log group has a retention period set by Terraform. If you leave it at "never expire", a busy demo can accumulate logs forever and quietly cost money. The Terraform configuration sets a finite retention in `infra/compute.tf`; change it if your learning window is longer.

The bootstrap log is at `/var/log/driveeasy-bootstrap.log`. Only `api.log` is shipped to CloudWatch; read the bootstrap log over SSM. It is the first place to look when an instance is unhealthy: it shows the S3 download, the secret fetch, the pip install, the migration, and the systemd start.

---

## Logs Insights queries

Open CloudWatch → Logs Insights → `/driveeasy/demo/api`.

**Recent 5xx:**

```
fields @timestamp, request_id, method, path, status_code, duration_ms
| filter status_code >= 500
| sort @timestamp desc
| limit 50
```

**Slow requests:**

```
fields @timestamp, request_id, method, path, status_code, duration_ms
| filter duration_ms > 500
| sort duration_ms desc
| limit 50
```

**Booking outcomes:**

```
fields @timestamp, request_id, status_code, duration_ms
| filter path = "/api/v1/bookings" and method = "POST"
| stats count() as requests,
        sum(status_code = 201) as created,
        sum(status_code = 409) as conflicts,
        sum(status_code = 422) as invalid
  by bin(5m)
```

**One request by ID:**

```
fields @timestamp, level, message, method, path, status_code, duration_ms
| filter request_id = "2e6f5f0c-6b1e-4a6f-8a4d-3f6a1c9b0e77"
| sort @timestamp asc
```

The last query is the one you will use most. It turns a support ticket into a timeline.

---

## The seven alarms

| Alarm | Metric | Threshold | What it usually means |
|---|---|---|---|
| `alb-5xx` | `HTTPCode_ELB_5XX_Count` | > 5 in 5 min | The ALB itself is failing: no healthy targets, bad listener, or a WAF/ALB error |
| `target-5xx` | `HTTPCode_Target_5XX_Count` | > 5 in 5 min | The app is returning 500s; check the logs |
| `unhealthy-hosts` | `UnHealthyHostCount` | ≥ 1 for 2 min | A target is failing `/health`; the ASG may replace it |
| `target-latency-p95` | `TargetResponseTime` p95 | > 1.5 s for 10 min | The app or database is slow |
| `asg-cpu` | `CPUUtilization` | > 70% for 10 min | Load is high, or a runaway process |
| `db-cpu` | `CPUUtilization` | > 80% for 10 min | Slow queries, missing index, or undersized instance |
| `db-free-storage` | `FreeStorageSpace` | < 5 GiB | Data growth or a runaway table |

Each alarm sends to the SNS topic and also sends an OK notification when it recovers. If `alert_email` is set, the topic has an email subscription; you must confirm the subscription before messages arrive. That confirmation email is easy to miss.

!!! warning "Alarm fatigue is a design problem"
    Seven alarms for a demo is already a lot. In production, page only on symptoms that require action (5xx, latency, unhealthy hosts), and send the rest to a daily digest. An alarm that fires every day and is ignored is worse than no alarm.

### Missing alarms worth adding

- **WAF blocked requests** — a spike may be an attack or a bad rule.
- **ASG at max capacity** — the app cannot scale further.
- **RDS connections** — near `max_connections`.
- **Expired holds not swept** — the worker is stuck.
- **S3 4xx on presigned uploads** — CORS or clock skew.
- **Certificate expiry** — ACM renews automatically, but a failed validation is silent until it expires.

---

## The dashboard

`terraform output cloudwatch_dashboard_name` names a dashboard with four widgets:

1. **Requests and 5xx** — ALB request count, ELB 5xx, target 5xx.
2. **Latency** — p50 and p95 target response time.
3. **Instance CPU** — average across the ASG.
4. **RDS CPU and connections** — two metrics on one chart.

The dashboard is a starting point, not a control room. It deliberately shows the metrics that map to the chapters: traffic, errors, latency, compute, and database.

---

## Reading a failure

Suppose the `target-5xx` alarm fires. A good sequence:

1. **Scope it.** Is it one target or all? Check `UnHealthyHostCount` and the target group.
2. **Find the requests.** Logs Insights: `filter status_code >= 500 | sort @timestamp desc | limit 50`.
3. **Pick one request.** Copy its `request_id`, then query by ID.
4. **Read the exception.** The `exception` field has the stack trace.
5. **Check the dependency.** If the error is a database timeout, look at RDS CPU, connections, and slow query logs.
6. **Check recent changes.** A deploy, a migration, a security group change, or a secret rotation.
7. **Fix and verify.** Watch the alarm return to OK; do not just silence it.

The `request_id` is what makes step 2→3 fast. Without it, you are grepping timestamps.

---

## Cost model

Prices move. Treat this as an order-of-magnitude estimate for `us-east-1`, not a quote. The shape matters more than the exact dollars.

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
| **Total** | | **≈ $90/month** |

The two biggest line items are the NAT Gateway and the ALB. They are fixed costs: they charge by the hour whether anyone uses the app or not. That is why "deploy for an afternoon" is a reasonable learning strategy and "leave it running for a month" is a $90 habit.

### What changes the number

| Change | Effect |
|---|---|
| `single_nat_gateway = false` | +$33/month |
| `db_multi_az = true` | roughly doubles the RDS line |
| `app_instance_type = "t3.small"` | +$8/month per instance |
| `app_desired_capacity = 2` | +$8/month plus ALB LCU |
| Flow logs (if you add them) | +CloudWatch ingestion/storage |
| WAF logging enabled | +CloudWatch or S3 |
| Data transfer out | grows with traffic; CloudFront helps |
| Backups beyond the free retention | +storage |

### Free tier reality

A new AWS account may cover some EC2, S3, and RDS usage for 12 months. It does **not** cover the NAT Gateway, the ALB, or WAF in any meaningful way. Check the current AWS Free Tier page before assuming a lab is free.

---

## Budget

Terraform creates an AWS Budget by default:

```hcl
monthly_budget_usd = 100
alert_email        = "you@example.com"
```

The budget sends two notifications:

- **Actual > 80%** of the monthly limit.
- **Forecasted > 100%** of the monthly limit.

Budgets are account-wide, not stack-scoped. In a fresh learning account, the demo is the only thing running, so the number is meaningful. In a shared account, delete the `aws_budgets_budget.monthly` block in `infra/observability.tf` and rely on the central budget.

!!! warning "A budget is not a hard stop"
    AWS Budgets notify; they do not stop resources by default. You can attach a budget action to stop or terminate resources, but that is a blunt instrument and can break other workloads. The reliable cost control is teardown.

---

## Lab: write a query and read an alarm

1. Generate traffic:

```bash
for i in $(seq 1 50); do
  curl -s -o /dev/null "https://api.example.com/api/v1/cars"
done
```

2. In Logs Insights, run the "recent 5xx" query. It should return nothing.
3. Break something on purpose: stop the API service on one instance via SSM (`sudo systemctl stop driveeasy-api`). The ALB marks it unhealthy; the `unhealthy-hosts` alarm fires after two minutes.
4. Find the failed health checks in the ALB metrics and the absence of request logs from that instance.
5. Restart the service. The alarm returns to OK.

The lesson: metrics tell you *that* something is wrong, logs tell you *why*, and the request ID connects the two.

---

## Common mistakes

| Mistake | Symptom | Fix |
|---|---|---|
| No log retention | Storage grows forever | Set a retention period |
| Logging headers or bodies | Secrets and PII in logs | Log metadata only |
| Alarm on every 4xx | Noise; 4xx is usually the client | Alarm on 5xx and latency |
| No OK actions | You never know when it recovered | Set `ok_actions` |
| Dashboard with 30 widgets | Nobody reads it | Four widgets that map to decisions |
| Budget with no confirmed email | No notifications arrive | Confirm the SNS subscription |
| Ignoring the NAT Gateway | The bill is a surprise | Destroy when done, or use endpoints |
| `treat_missing_data = "breaching"` | Alarms fire when there is no traffic | Use `notBreaching` for sparse metrics |

---

## Check yourself

??? question "Why does the app log a request ID instead of the full request?"
    The ID lets you correlate one request across logs without storing JWTs, personal data, or file contents. The response echoes it so a user can report it.

??? question "What is the difference between `alb-5xx` and `target-5xx`?"
    `alb-5xx` counts errors generated by the load balancer (no healthy target, listener problem). `target-5xx` counts errors returned by the application. The first points at infrastructure, the second at code or dependencies.

??? question "Why is the NAT Gateway the largest fixed cost?"
    It charges an hourly rate plus data processing, and it runs whether or not there is traffic. The ALB has a similar hourly charge. Compute and storage scale down; these do not.

??? question "What would you alarm on for the expiry worker?"
    A custom metric or a log-based metric for expired holds processed. If the count stays at zero while pending holds exist, the worker is stuck. The database is the source of truth; the alarm should compare pending-and-expired rows to sweep activity.

??? question "Why not enable flow logs and WAF logging by default?"
    They are useful but add ingestion and storage cost, and they generate a lot of data for a small demo. They are left out of the core configuration so the default bill stays predictable; add them as an exercise when you need them.

---

Next: [11 · Terraform and CI/CD](11-terraform-cicd.md)
