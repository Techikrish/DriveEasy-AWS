# DriveEasy

**A production-style car rental platform built to teach AWS end to end.** The app is deliberately small enough to read in an afternoon. The infrastructure, the failure labs, and the reasoning behind each decision are the point.

![DriveEasy home page](docs/assets/screenshots/01-home.png)

DriveEasy lets a customer search a real fleet, hold a car for fifteen minutes, confirm a booking, upload documents, and manage the trip. Staff can inspect every reservation and verify documents. Admins can add cars, change rates, retire vehicles, and block maintenance windows.

The centrepiece is a database guarantee: **the same car cannot be double-booked, even if fifty requests arrive at the same instant.** That guarantee is enforced by PostgreSQL, not by application code, so it survives multiple API instances, retries, and race conditions.

---

## What you will learn

| Area | What the project demonstrates |
|---|---|
| Networking | A two-AZ VPC, public/private subnets, one NAT Gateway, route tables, security groups |
| Compute | ALB, target groups, health checks, launch templates, Auto Scaling, instance refresh |
| Data | RDS PostgreSQL, Multi-AZ option, automated backups, private subnet placement |
| The hard part | A PostgreSQL exclusion constraint that makes overlapping bookings impossible |
| Storage | Private S3 buckets, presigned uploads, CloudFront with Origin Access Control |
| Security | IAM roles, Secrets Manager, WAF managed rules, TLS, least-privilege buckets |
| Operations | JSON logs, CloudWatch alarms, dashboard, SNS alerts, AWS Budget |
| Delivery | One commented Terraform root, remote state, GitHub Actions with OIDC, rolling instance refresh |
| Failure | Concurrency, expired holds, instance loss, database failover, WAF bursts, restore drills |
| Cost | A realistic monthly estimate and a teardown checklist |

The full curriculum lives in [`docs/`](docs/index.md), and the long-form article lives in [`article/aws-from-zero-to-production.md`](article/aws-from-zero-to-production.md).

### Documentation site

The curriculum is also built as a static site with MkDocs Material. The
`Docs` workflow (`.github/workflows/pages.yml`) deploys it to GitHub Pages on
every push to `main` that changes the docs. It passes the Pages base URL into
the build, so canonical links and the sitemap match the public site. Before the
first run, set **Settings → Pages → Build and deployment → Source** to
**GitHub Actions**. After the workflow succeeds, open the URL shown on the
`github-pages` environment.

---

## The core guarantee

A booking is valid only if the car is free for the entire date range. Most implementations check availability and then insert, which leaves a race window:

```
Request A: SELECT ... no conflict
Request B: SELECT ... no conflict
Request A: INSERT booking
Request B: INSERT booking        <-- double-booked
```

DriveEasy closes the window in the database. Bookings and maintenance both write to one `car_blocks` table, and a GiST exclusion constraint rejects any overlap for the same car:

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

The API creates the booking, the block, the payment, and the audit entry in one transaction. If two requests race, PostgreSQL lets exactly one commit. The loser receives `409 Conflict` with `car_unavailable`. The same constraint also prevents a maintenance window from overlapping a reservation.

Dates are half-open: a booking from 3 December to 6 December occupies `[2026-12-03, 2026-12-06)`. The car can be rented again on 6 December. This is the same convention PostgreSQL ranges use, and it removes a whole class of off-by-one bugs.

The test suite proves it:

- 50 concurrent requests for the same car and dates → exactly **1 × 201**, **49 × 409**.
- 20 concurrent retries with the same `Idempotency-Key` → exactly **1 booking**.

---

## Architecture

```mermaid
flowchart LR
    User[Customer browser] -->|app.example.com| CF[CloudFront]
    CF -->|OAC| WebS3[(S3 web bucket)]
    User -->|api.example.com| R53[Route 53]
    R53 --> WAF[AWS WAF]
    WAF --> ALB[Application Load Balancer]
    ALB --> ASG[EC2 Auto Scaling group]
    ASG --> API[FastAPI]
    API --> RDS[(RDS PostgreSQL)]
    API --> Media[(S3 media)]
    API --> Docs[(S3 documents)]
    ASG --> CW[CloudWatch Logs]
    CW --> Alarms[Alarms + SNS]
```

Two hostnames, two paths:

- `app.example.com` → CloudFront → private S3 bucket (React SPA). CloudFront reaches S3 through Origin Access Control; the bucket is not public.
- `api.example.com` → Route 53 → WAF → ALB → EC2 instances in private subnets → RDS in private subnets.

The API instances have no public IPs. They reach S3 through a gateway VPC endpoint, and Secrets Manager and other AWS APIs through a NAT Gateway. RDS accepts traffic only from the app security group. The ALB is the only public entry point besides CloudFront.

### Request flow: booking a car

1. The SPA asks `GET /api/v1/cars?start_date=…&end_date=…`.
2. The API filters out cars with a conflicting `car_blocks` row.
3. The customer clicks **Hold this car**. The SPA sends `POST /api/v1/bookings` with an `Idempotency-Key`.
4. In one transaction, the API inserts the booking, the `car_blocks` row, an authorized payment, and a history entry.
5. A PostgreSQL exclusion constraint either accepts the block or raises `23P01`. The API maps that to `409`.
6. The customer has fifteen minutes to confirm. Confirmation captures the simulated payment. Expiry releases the block.

### Why this shape?

- **One availability table.** If bookings and maintenance lived in separate tables, availability would need a union and could drift. One table, one constraint.
- **Stateless API.** No in-memory lock. Any instance can serve any request, which is what makes the Auto Scaling group safe.
- **Private data plane.** The database and buckets are never public. The only way in is a signed request or a presigned URL.
- **Boring deployment.** A release tarball in S3, a launch template that downloads it at boot, and an instance refresh. No container registry required for the core lesson.

---

## Stack

| Layer | Choice | Why |
|---|---|---|
| API | FastAPI + SQLAlchemy 2 + Pydantic 2 | Typed, fast to read, OpenAPI for free |
| Database | PostgreSQL 16 | Exclusion constraints, ranges, `FOR UPDATE SKIP LOCKED` |
| Frontend | React 19 + TypeScript + Vite | Small SPA, no framework overhead |
| Styling | Hand-written CSS | No build-time design system to hide the layout |
| Object storage | Amazon S3 | Presigned uploads, private documents, CloudFront origin |
| CDN | CloudFront + OAC | HTTPS, caching, private S3 origin |
| Edge security | AWS WAF | Managed rule groups + per-IP rate limit |
| Compute | EC2 + ALB + Auto Scaling | Shows the primitives Terraform is actually managing |
| Database hosting | RDS PostgreSQL | Backups, failover, encryption, private networking |
| Secrets | Secrets Manager | Database URL and JWT secret, fetched at boot |
| Observability | CloudWatch + SNS | Logs, metrics, alarms, dashboard, budget |
| IaC | Terraform 1.9+ | One readable root, remote state, reviewable plans |
| CI/CD | GitHub Actions + OIDC | No long-lived AWS keys in GitHub |
| Local runtime | Docker Compose + PostgreSQL + object storage | Real database and S3 API without cloud spend |

---

## Repository layout

```
app/                  FastAPI application
  api/routes/         auth, cars, bookings, documents, admin
  core/               settings, logging, security, errors
  db/                 engine, session, base
  domain/             enums shared by models and schemas
  models/             SQLAlchemy models, including car_blocks
  schemas/            Pydantic request/response models
  services/           booking transaction, pricing, storage, expiry
alembic/              schema migrations
tests/                API, concurrency, expiry, document, constraint tests
web/                  React SPA
  src/pages/          search, detail, checkout, confirmation, trips, admin
  e2e/                Playwright customer and staff journeys
infra/
  bootstrap/          S3 state bucket + DynamoDB lock table (separate state)
  *.tf                one root: network, security, storage, database, compute,
                      ALB, CloudFront, DNS, WAF, observability, GitHub OIDC
  user_data.sh.tftpl  the EC2 boot script
  README.md           read this first if Terraform is new
deploy/               release build, API rollout, SPA publish
docs/                 MkDocs curriculum and screenshots
article/              the long-form Medium article
.github/workflows/    CI, Terraform, deploy
docker-compose.yml    Postgres + S3-compatible storage for local work
Makefile              local developer commands
```

---

## Quick start

Requirements: **Python 3.12+**, **Docker**, **Make**, and **Node 20+** for the UI.

```bash
git clone <your-fork-url> driveeasy
cd driveeasy

make up        # start Postgres + object storage, create buckets
make migrate   # create the schema, including btree_gist
make seed      # demo users, locations, and 12 cars
make api       # http://localhost:8000/docs
```

In a second terminal:

```bash
cd web
npm install
npm run dev    # http://localhost:5173
```

The Vite dev server proxies `/api`, `/health`, and `/ready` to `127.0.0.1:8000`, so there is no CORS setup for local development.

### Demo accounts

| Role | Email | Password | What they can do |
|---|---|---|---|
| Customer | `customer@driveeasy.dev` | `Customer123!` | Search, book, upload documents, cancel |
| Staff | `staff@driveeasy.dev` | `Staff123!` | See all reservations, verify documents, advance status |
| Admin | `admin@driveeasy.dev` | `Admin123!` | Everything staff can do, plus fleet and maintenance |

### Health checks

```bash
curl http://localhost:8000/health    # liveness
curl http://localhost:8000/ready     # database + both S3 buckets
curl http://localhost:8000/version
```

`/health` answers even when dependencies are down, and the ALB target group uses it. `/ready` returns `503` if the database or either bucket is unreachable; use it for deployment gates, not instance replacement.

---

## The app in pictures

| Search | Car detail |
|---|---|
| ![Search results](docs/assets/screenshots/02-search-results.png) | ![Car detail](docs/assets/screenshots/03-car-detail.png) |

| Checkout | Hold confirmation |
|---|---|
| ![Checkout](docs/assets/screenshots/04-checkout.png) | ![Hold](docs/assets/screenshots/05-hold-confirmation.png) |

| My trips | Fleet desk |
|---|---|
| ![My trips](docs/assets/screenshots/07-my-trips.png) | ![Fleet desk](docs/assets/screenshots/09-admin-fleet.png) |

---

## API surface

All endpoints are under `/api/v1`. Errors share one shape:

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

| Method | Path | Purpose |
|---|---|---|
| POST | `/auth/register` | Create a customer account |
| POST | `/auth/login` | Get a JWT |
| GET | `/auth/me` | Current user |
| GET | `/locations` | Rental locations |
| GET | `/cars` | Search by location, dates, category, seats |
| GET | `/cars/{id}` | Car detail |
| GET | `/cars/{id}/availability` | Blocked date ranges |
| POST | `/bookings` | Create a hold (supports `Idempotency-Key`) |
| GET | `/bookings` | List my bookings; staff see all |
| GET | `/bookings/{id}` | Booking detail |
| PATCH | `/bookings/{id}` | Change dates, extras, or staff status |
| POST | `/bookings/{id}/confirm` | Capture payment and confirm |
| POST | `/bookings/{id}/cancel` | Cancel and release dates |
| GET | `/bookings/{id}/history` | Audit trail |
| POST | `/bookings/{id}/documents/presign` | Presigned document upload |
| POST | `/bookings/{id}/documents/{doc_id}/confirm` | Confirm the upload |
| GET | `/bookings/{id}/documents` | List documents |
| GET | `/bookings/{id}/documents/{doc_id}/download` | Short-lived download URL |
| GET | `/admin/cars` | Fleet inventory (staff/admin) |
| POST | `/admin/cars` | Add a car (admin) |
| PATCH | `/admin/cars/{id}` | Update a car (admin) |
| POST | `/admin/cars/{id}/maintenance` | Block dates for maintenance |
| POST | `/admin/cars/{id}/images/presign` | Presigned car-photo upload |
| POST | `/admin/cars/{id}/images/confirm` | Attach the uploaded photo |
| GET | `/admin/bookings` | All bookings (staff/admin) |
| PATCH | `/admin/documents/{id}/verify` | Verify or reject a document |

---

## Testing

```bash
make test        # 47 API and database tests
make lint        # ruff
cd web
npm run typecheck
npm run build
npm run e2e      # 4 Playwright journeys
```

The suite runs against **real PostgreSQL 16** and an **S3-compatible API**, not mocks. The important cases:

| Test | What it proves |
|---|---|
| `test_fifty_concurrent_bookings_create_exactly_one` | 50 simultaneous requests, one winner |
| `test_concurrent_idempotent_retries_return_one_booking` | Retries do not duplicate a hold |
| `test_overlapping_booking_is_rejected_by_database` | Raw SQL hits `23P01` |
| `test_maintenance_block_conflicts_with_booking` | One constraint covers both kinds |
| `test_expired_hold_releases_the_car` | The expiry worker frees dates |
| `test_document_upload_and_download` | Presign → upload → confirm → download |
| `test_customer_cannot_read_another_customers_booking` | Ownership checks |

The Playwright journeys cover the public site, a full customer booking (hold → confirm → cancel), the admin fleet desk, and a mobile viewport. Screenshots are committed under `docs/assets/screenshots/`.

---

## Deploying to AWS

You need an AWS account, Terraform 1.9+, and a Route 53 domain for the full HTTPS UI. The domain is optional only for API smoke tests; the hosted SPA needs it to call the API without mixed-content blocking.

> **New to Terraform?** Read [`infra/README.md`](infra/README.md) before you run anything. It lists the files in reading order, draws the dependency chain, and explains why this project uses one root instead of a module tree. Chapter 11 goes deeper.

### 1. Bootstrap remote state

Run these from the repository root:

```bash
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap apply \
  -var state_bucket_name=driveeasy-terraform-state-<unique-suffix> \
  -var lock_table_name=driveeasy-terraform-locks
```

Copy the output values into `infra/backend.tf` using `infra/backend.tf.example` as the template, then initialise with `-migrate-state`:

```bash
terraform -chdir=infra init -migrate-state
```

### 2. Configure the environment

```bash
cp infra/terraform.tfvars.example infra/terraform.tfvars
# edit infra/terraform.tfvars: owner, alert_email, domain_name, github_repo
terraform -chdir=infra init
terraform -chdir=infra plan -out=tfplan
terraform -chdir=infra apply tfplan
```

The plan creates roughly **100 resources**, depending on optional features. Expect the first apply to take 15–25 minutes because RDS and CloudFront are slow to create.

Important outputs:

```bash
terraform -chdir=infra output app_url
terraform -chdir=infra output api_url
terraform -chdir=infra output alb_dns_name
terraform -chdir=infra output database_secret_arn
terraform -chdir=infra output artifacts_bucket_name
terraform -chdir=infra output autoscaling_group_name
terraform -chdir=infra output cloudfront_distribution_id
terraform -chdir=infra output target_group_arn
```

### 3. Publish the first release

The launch template expects an API tarball at `s3://<artifacts>/releases/latest/driveeasy-api.tar.gz` and the SPA in the web bucket.

```bash
export ARTIFACTS_BUCKET=$(terraform -chdir=infra output -raw artifacts_bucket_name)
export ASG_NAME=$(terraform -chdir=infra output -raw autoscaling_group_name)
export WEB_BUCKET=$(terraform -chdir=infra output -raw web_bucket_name)
export DISTRIBUTION_ID=$(terraform -chdir=infra output -raw cloudfront_distribution_id)
export API_BASE_URL=$(terraform -chdir=infra output -raw api_url)

./deploy/deploy_api.sh
./deploy/deploy_web.sh
```

`deploy_api.sh` builds the release, uploads it, and starts an instance refresh. `deploy_web.sh` builds the SPA, syncs hashed assets with a one-year cache, uploads `index.html` with `no-cache`, and invalidates CloudFront.

### 4. DNS and HTTPS

Set `domain_name` and `hosted_zone_id` (or leave the zone ID empty for lookup). Terraform creates `app.<domain>` and `api.<domain>`, requests an ACM certificate in `us-east-1` for CloudFront, validates it with Route 53, creates the CloudFront alias, and attaches the API certificate to the ALB. The ALB redirects HTTP to HTTPS once a certificate exists.

If you skip the domain, Terraform still creates the CloudFront and ALB hostnames, but the API is HTTP-only. A browser loading the HTTPS SPA will block those calls as mixed content. Use the domain path for the full UI, or use `curl` against the ALB for API smoke tests.

### 5. GitHub Actions

Set `github_repo = "owner/name"` and apply. Terraform creates an OIDC provider and a deploy role restricted to that repository. Add these repository secrets and variables:

| Kind | Name | Value |
|---|---|---|
| Secret | `AWS_DEPLOY_ROLE_ARN` | `terraform -chdir=infra output -raw github_deploy_role_arn` |
| Secret | `AWS_TERRAFORM_ROLE_ARN` | A role allowed to manage the stack |
| Variable | `AWS_REGION` | `us-east-1` |
| Variable | `ARTIFACTS_BUCKET` | Terraform output |
| Variable | `ASG_NAME` | Terraform output |
| Variable | `WEB_BUCKET` | Terraform output |
| Variable | `CLOUDFRONT_DISTRIBUTION_ID` | `cloudfront_distribution_id` output |
| Variable | `API_BASE_URL` | `https://api.example.com` |

The `Deploy` workflow assumes the role with OIDC, builds both artifacts, publishes them, and waits for the instance refresh. No AWS access keys are stored in GitHub.

---

## Operations

### Logs

The API writes JSON lines to `/var/log/driveeasy/api.log`. The CloudWatch agent ships them to the log group `/driveeasy/demo/api`. Each request log includes method, path, status, duration, and request ID. A CloudWatch Logs Insights query:

```
fields @timestamp, request_id, method, path, status_code, duration_ms
| filter status_code >= 500
| sort @timestamp desc
| limit 50
```

### Alarms

Terraform creates seven alarms:

- ALB 5XX count
- Target 5XX count
- Unhealthy target count
- Target response time p95
- ASG CPU utilisation
- RDS CPU utilisation
- RDS free storage space

All alarms publish to an SNS topic. Set `alert_email` to receive them.

### Dashboard

`terraform -chdir=infra output cloudwatch_dashboard_name` names a dashboard with ALB, ASG, and RDS widgets. Open it in the CloudWatch console after the first deploy.

### Budget

`monthly_budget_usd` creates an AWS Budget with an alert at 80% of actual spend and another at 100% of the forecast. Budgets are account-wide; the demo stack is the only thing in a fresh account, so the number is meaningful. If your account already has central budgets, delete the `aws_budgets_budget.monthly` block and keep the alarms.

---

## Failure labs

Each lab has a procedure, expected output, and explanation in the docs.

| Lab | What you break | What you should see |
|---|---|---|
| Double booking | 50 parallel booking requests | 1 success, 49 conflicts |
| Maintenance overlap | Block a car over a booking | `409`, no overlapping rows |
| Idempotent retry | Replay the same key | Same booking, no duplicate |
| Expired hold | Wait out the hold | Car returns to search |
| Instance loss | Terminate an API instance | ALB routes to the survivor, ASG replaces it |
| Database failover | Reboot RDS with Multi-AZ | Brief 5xx, automatic recovery |
| Document access | Request another user's document | `404`, not `403` (no existence leak) |
| WAF burst | Send rapid requests | `403` from WAF, ALB stays healthy |
| Bad input | Send oversized/invalid payloads | `422` or `400`, no 500 |
| Backup restore | Restore a snapshot | Booking history intact to the restore point |

---

## Cost

A single-AZ demo in `us-east-1`, running 24/7:

| Service | Configuration | Approx. monthly |
|---|---|---|
| ALB | 1 load balancer, minimal LCU | $18 |
| NAT Gateway | 1 gateway + 10 GB | $33 |
| EC2 | 1 × t3.micro | $8 |
| RDS | db.t4g.micro, 20 GB gp3 | $14 |
| S3 | 4 buckets, a few GB | $2 |
| CloudFront | low traffic | $2 |
| WAF | 1 ACL + managed rules | $6 |
| CloudWatch | logs, alarms, dashboard | $3 |
| Secrets Manager | 2 secrets | $1 |
| Route 53 | 1 hosted zone | $1 |
| **Total** | | **≈ $88/month** |

The NAT Gateway and ALB dominate. For a learning session, run `terraform destroy` when you are done. The budget alarm is a safety net, not a substitute for teardown.

### Teardown

```bash
terraform -chdir=infra destroy
```

The S3 buckets are versioned, so a bucket with old versions or delete markers will block deletion. Empty every version first, from the repository root, before you destroy the stack:

```bash
for bucket in \
  "$(terraform -chdir=infra output -raw web_bucket_name)" \
  "$(terraform -chdir=infra output -raw media_bucket_name)" \
  "$(terraform -chdir=infra output -raw documents_bucket_name)" \
  "$(terraform -chdir=infra output -raw artifacts_bucket_name)"; do
  aws s3api list-object-versions --bucket "$bucket" --output json \
    | jq -r '(.Versions[]?, .DeleteMarkers[]?) | "\(.Key) \(.VersionId)"' \
    | while read -r key version; do
        aws s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version"
      done
done
```

Then run `terraform destroy`. Delete the bootstrap state bucket and lock table manually only after you are sure you will not need the state again.

---

## Design decisions worth arguing about

- **EC2 instead of ECS.** Containers hide the launch template, user data, and instance refresh mechanics that many AWS learners are trying to understand. The same app can move to ECS later; the database guarantee does not change.
- **One NAT Gateway by default.** Two NAT Gateways double a large fixed cost. The trade-off is that AZ failure takes out egress for the private subnets. `single_nat_gateway = false` is the production setting.
- **Single-AZ RDS by default.** `db_multi_az = true` is one variable away, but the demo does not need a standby to teach the booking constraint. The failover lab asks you to turn it on deliberately.
- **Mock payments.** A real payment provider would add PCI scope and a third-party dependency to a lesson about AWS. The `Payment` row has the same shape a real integration would use.
- **No Redis.** Availability is a database query, not a cache. Caching it would create the exact staleness bug the project is designed to avoid.
- **Documents are private.** Uploads go directly to S3 with a presigned POST; the API never proxies file bytes. Downloads are short-lived presigned GETs.

---

## Security notes

- The S3 buckets block all public access. CloudFront uses OAC, not a public bucket policy.
- RDS is in private subnets and accepts traffic only from the app security group.
- API instances have no public IPs and use an instance profile for S3, Secrets Manager, and CloudWatch.
- The database password is generated by Terraform and stored in Secrets Manager. It is never in user data or the repository.
- JWTs are signed with a secret stored in Secrets Manager and rotated by replacing the secret version.
- WAF adds managed rule groups and a per-IP rate limit in front of the ALB.
- The API returns `404` for resources the caller does not own, so it does not reveal that a booking or document exists.
- GitHub Actions uses OIDC. There are no long-lived AWS keys in repository secrets.

This is a teaching project, not a certified payment platform. Before using it for real rentals, add a payment provider, identity verification, audit retention, penetration testing, and a privacy review.

---

## Documentation and article

- **Docs site:** [`docs/index.md`](docs/index.md) — twelve chapters, ten diagrams, labs, quizzes, and troubleshooting.
- **Article:** [`article/aws-from-zero-to-production.md`](article/aws-from-zero-to-production.md) — one long read that walks from the first `terraform init` to a production-shaped deployment.
- **Deploy notes:** [`deploy/README.md`](deploy/README.md)

Build the docs locally:

```bash
python -m venv .venv-docs
.venv-docs/bin/pip install -r docs/requirements.txt
.venv-docs/bin/mkdocs serve
```

---

## License

MIT. Use it, fork it, break it, and write down what you learned.
