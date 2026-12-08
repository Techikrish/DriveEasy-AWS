# 02 · Architecture

!!! abstract "Chapter goals"
    Draw the system from memory, trace a request through every hop, and explain why each boundary exists.

---

## The picture

```mermaid
flowchart TB
    subgraph Browser
        SPA[React SPA]
    end

    subgraph Edge
        CF[CloudFront + OAC]
        WAF[AWS WAF]
        R53[Route 53]
    end

    subgraph VPC["VPC 10.20.0.0/16"]
        subgraph Public["Public subnets"]
            ALB[Application Load Balancer]
            NAT[NAT Gateway]
        end
        subgraph App["Private app subnets"]
            ASG[EC2 Auto Scaling group]
            API[FastAPI + uvicorn]
        end
        subgraph Data["Private data subnets"]
            RDS[(RDS PostgreSQL)]
        end
    end

    subgraph Storage
        WEB[(S3 web)]
        MEDIA[(S3 media)]
        DOCS[(S3 documents)]
        ART[(S3 artifacts)]
    end

    SPA -->|app.example.com| CF
    CF -->|OAC| WEB
    SPA -->|api.example.com| R53
    R53 --> WAF
    WAF --> ALB
    ALB --> ASG
    ASG --> API
    API --> RDS
    API --> MEDIA
    API --> DOCS
    ASG -->|release tarball| ART
    ASG -->|S3, Secrets Manager, logs| NAT
```

Two hostnames, two paths:

- **`app.example.com`** → CloudFront → private S3 bucket. CloudFront is the only public reader of the SPA bucket, using Origin Access Control (OAC). The bucket policy allows the distribution, not the internet.
- **`api.example.com`** → Route 53 → WAF → ALB → EC2 → RDS. The ALB is the only public entry point into the VPC. The instances and database have no public IPs.

The SPA and the API are separate origins. That is deliberate: static assets and JSON have different caching, security, and failure characteristics. CloudFront is excellent at the first; an ALB with health checks is the right tool for the second.

---

## Why not put the API behind CloudFront too?

You can. Many production systems do, especially when they want a single hostname and CloudFront's global TLS. But it adds a layer that hides the ALB mechanics this course is teaching:

- CloudFront would cache or forward based on path patterns.
- WAF could sit on CloudFront instead of the ALB.
- The ALB would need to trust `X-Forwarded-For` from CloudFront, not just from the internet.

For a learning project, the split makes the request path visible. For a global product, a single CloudFront distribution in front of both origins is a reasonable next step. The important invariant is the same: the S3 bucket stays private and the API stays behind WAF.

---

## The resource inventory

Terraform creates roughly 100 resources. The count moves with optional features. The important groups, and the file that owns each one:

| Group | File | Resources | Why it exists |
|---|---|---|---|
| Network | `network.tf` | VPC, 6 subnets, IGW, NAT, route tables, S3 endpoint | Isolate tiers and provide egress |
| Security groups | `security_groups.tf` | ALB, app, database groups and 10 rules | Allow only the traffic each tier needs |
| Storage | `storage.tf` | 3 private S3 buckets, policies, CORS, lifecycle | Media, documents, releases |
| Database | `database.tf` | RDS, subnet group, secret | Durable transactional storage |
| Compute | `compute.tf` | IAM role, launch template, ASG, log group, scaling | Run and scale the API |
| Load balancing | `load_balancer.tf` | ALB, target group, HTTP/HTTPS listeners | Accept and forward public traffic |
| Edge | `cdn.tf` | Web bucket, OAC, CloudFront, bucket policy | Serve the SPA over HTTPS |
| WAF | `waf.tf` | Web ACL, managed rules, rate rule, association | Filter bad traffic |
| Observability | `observability.tf` | 7 alarms, dashboard, SNS topic, budget | Know when something is wrong |
| CI | `github_oidc.tf` | GitHub OIDC provider, deploy role | Deploy without static keys |
| DNS | `dns.tf` | ACM certificates, validation records, aliases | HTTPS on custom domains |

You can see the exact list with:

```bash
cd infra
terraform state list | sort
```

---

## Trace a search request

A customer opens the app and searches San Francisco for next weekend.

1. **CloudFront** serves `index.html` and the hashed JS/CSS from S3. The HTML is cached with `no-cache`; the assets are immutable for a year.
2. The SPA calls `GET https://api.example.com/api/v1/cars?location_id=…&start_date=…&end_date=…`.
3. **Route 53** resolves `api.example.com` to the ALB alias.
4. **WAF** evaluates the request against managed rule groups and the rate limit.
5. The **ALB** picks a healthy target from the target group. Health checks hit `/health` every 15 seconds.
6. **FastAPI** validates the query, asks PostgreSQL for cars without a conflicting `car_blocks` row, and returns JSON.
7. The API writes a JSON access log line. The CloudWatch agent ships it to the log group.

The response includes `Cache-Control: no-store` for API routes. Availability is not cacheable: a cached "available" answer is exactly the double-booking bug in a different layer.

---

## Trace a booking

```mermaid
sequenceDiagram
    autonumber
    participant B as Browser
    participant A as ALB
    participant API as FastAPI
    participant DB as PostgreSQL
    participant S3 as S3 / Secrets

    B->>A: POST /api/v1/bookings + Idempotency-Key
    A->>API: forward
    API->>DB: BEGIN
    API->>DB: SELECT car, locations
    API->>DB: INSERT booking (pending, expires_at)
    API->>DB: INSERT car_blocks [start, end)
    Note over DB: GiST exclusion constraint checks overlap
    alt no overlap
        DB-->>API: commit
        API->>DB: INSERT payment (authorized), history
        API-->>B: 201 Created + booking
    else overlap
        DB-->>API: 23P01 exclusion violation
        API->>DB: ROLLBACK
        API-->>B: 409 car_unavailable
    end
    B->>A: POST /bookings/{id}/confirm
    A->>API: forward
    API->>DB: lock booking, capture payment, status=confirmed
    API-->>B: 200 confirmed
```

The transaction is the unit of correctness. The payment and history rows are in the same commit as the block, so a crash cannot leave a block without a booking or a payment without a block.

The confirm step is separate because the customer needs a payment window. A pending booking holds the dates for 15 minutes. If the customer disappears, a worker deletes the block and marks the payment failed. `FOR UPDATE SKIP LOCKED` lets several API instances run the sweep without fighting.

---

## Trust boundaries

```mermaid
flowchart LR
    Internet((Internet)) -->|443| Edge[CloudFront / WAF]
    Edge -->|private origin| ALB[ALB]
    ALB -->|app SG| EC2[EC2]
    EC2 -->|db SG, 5432| RDS[(RDS)]
    EC2 -->|IAM role| AWS[AWS APIs]
    EC2 -->|NAT| Internet
    Browser[Browser] -->|presigned PUT/POST| S3[(S3)]
```

There are five boundaries worth naming:

1. **Internet → edge.** Only 443 is open. WAF filters before the ALB sees the request. Security groups allow only the WAF/ALB path.
2. **ALB → app.** The app security group accepts traffic from the ALB security group, not from `0.0.0.0/0`.
3. **App → database.** The database security group accepts 5432 from the app security group only. RDS is in private subnets with no route to the internet.
4. **App → AWS APIs.** The instance profile grants S3, Secrets Manager, CloudWatch, and SSM permissions. No access keys are stored on disk.
5. **Browser → S3.** Uploads and downloads use short-lived presigned URLs. The bucket itself blocks public access.

The API returning `404` instead of `403` for another customer's booking is part of the boundary: it does not confirm that the resource exists.

---

## Why these services?

| Decision | Alternative | Why this choice |
|---|---|---|
| EC2 + ASG | ECS/Fargate | Shows launch templates, user data, instance refresh, and ALB target registration |
| ALB | API Gateway | Cheaper for this shape; HTTP/2, health checks, and host routing are enough |
| RDS PostgreSQL | Aurora Serverless | Predictable cost; the exclusion constraint is the lesson, not Aurora |
| S3 + CloudFront | Amplify / Vercel | Keeps the whole stack in one AWS account and one Terraform state |
| WAF on ALB | WAF on CloudFront | Protects the API origin directly; the SPA is static and low-risk |
| NAT Gateway | VPC endpoints | NAT is simpler to explain; endpoints are a cost/security optimisation |
| Secrets Manager | SSM Parameter Store | Native rotation hooks and a clear secret ARN |
| GitHub OIDC | IAM access keys | No long-lived credentials in GitHub |

Each choice has a production upgrade path. The docs call those out where they matter.

---

## What the app does not have

- No service mesh, no Kubernetes, no sidecar.
- No Redis cache. Availability is a database query; caching it would recreate the race.
- No message queue. The only asynchronous work is the expiry sweep, which is a database query.
- No Lambda. It would be a reasonable place for thumbnail generation or malware scanning, but it is not needed to teach the core.
- No multi-region. The failure labs cover instance and database failure, not region loss.

A smaller surface is easier to understand. The point is to make each remaining piece legible.

---

## Check yourself

??? question "Why does the SPA bucket not need a public bucket policy?"
    CloudFront uses Origin Access Control to sign requests to S3. The bucket policy grants access to the distribution's service principal, and public access is blocked. Users never talk to S3 directly for the SPA.

??? question "Why is the API's `Cache-Control` set to `no-store`?"
    Availability changes with every booking. A cached response could tell a customer a car is free after it has been reserved. Static assets are cacheable; availability is not.

??? question "What would break if the app subnets were public?"
    The instances would have public IPs and inbound routes. The security group would still restrict ports, but the attack surface grows and the NAT Gateway lesson disappears. More importantly, the architecture would no longer demonstrate a private data plane.

??? question "Where would you add a queue in this design?"
    A good candidate is post-booking work: sending email, generating a contract PDF, or scanning an uploaded document. The API would write an event after commit and a worker would process it. The booking transaction itself should stay synchronous and small.

---

Next: [03 · Local development](03-local-development.md)
