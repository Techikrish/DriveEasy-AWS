# 01 · Why DriveEasy

!!! abstract "Chapter goals"
    Understand the problem the project solves, the constraints that shaped it, and what you should be able to explain when you finish.

---

## A car rental site is a concurrency problem wearing a nice UI

Every rental company has the same failure mode: two customers reserve the same car for the same week. It usually happens at 2 a.m., during a sale, when the booking service is under load. The support ticket says "we were told the car was available." The root cause is almost always a read-then-write race:

1. Request A asks whether the car is free for 3–6 December. The answer is yes.
2. Request B asks the same question before A has written anything. The answer is also yes.
3. Both requests insert a booking.
4. The database accepts both, because a plain `INSERT` has no opinion about time ranges.

You can try to fix this with a mutex, a Redis lock, or a `SELECT ... FOR UPDATE` on the car row. Each works until it doesn't: the mutex is per-process, the Redis lock expires at the wrong moment, and the row lock is easy to forget in a new code path. The durable fix is to make overlapping rows impossible to store. That is what PostgreSQL exclusion constraints do, and it is the centre of this project.

DriveEasy is a small rental app wrapped around that guarantee. The UI is real enough to use. The AWS stack is production-shaped. The failure labs are designed to make the guarantee visible.

---

## The requirements that shaped the design

The app must support:

- Search by city, date range, category, and seats.
- Create a booking hold with a 15-minute payment window.
- Confirm, cancel, and change a booking.
- Upload a driver's licence, insurance certificate, or signed contract.
- Show booking history and an audit trail.
- Let staff verify documents and move a trip through its lifecycle.
- Let admins manage the fleet and block maintenance windows.
- Prevent overlapping bookings and overlapping maintenance.
- Survive multiple API instances, retries, and instance loss.
- Cost little enough to leave running for a few days.

Those requirements produce a specific architecture:

| Requirement | Consequence |
|---|---|
| No double booking | PostgreSQL exclusion constraint; one availability table |
| Multiple API instances | Stateless API; no in-memory locks |
| Safe retries | `Idempotency-Key` per customer, unique index |
| Private documents | S3 presigned POST and short-lived GET |
| Staff and customers | JWT roles; ownership checks that return `404` |
| Fleet maintenance | Maintenance rows share the booking constraint |
| Cheap demo | One NAT Gateway, single-AZ RDS by default |
| Reproducible | One commented Terraform root and a remote state bucket |
| Deployable without keys | GitHub OIDC and an instance profile |

---

## Why a car rental app?

A support-ticket queue is the usual AWS tutorial. It teaches CRUD, a database, and a queue. A rental app adds three things a ticket queue does not:

1. **Time ranges.** A ticket is open or closed. A booking occupies `[start, end)`, and overlap is the whole problem.
2. **Scarce inventory.** A ticket can be duplicated; a car cannot. The database has to enforce the scarcity.
3. **Real files.** A licence is private, larger than a JSON body, and must not pass through the API. That is a natural fit for presigned S3 uploads.

The domain also gives you a clean state machine, a pricing calculation, and a reason for an audit trail. None of it is decoration; each piece exercises an AWS service or a database feature you will meet in production.

---

## What "production-style" means here

This is a teaching project, so some things are deliberately simplified. The simplifications are explicit, not hidden:

| Simplified | Real production version |
|---|---|
| Mock payment provider | Stripe or Adyen, webhooks, idempotent capture |
| Single-region deployment | Multi-region active/passive, Route 53 health checks |
| One NAT Gateway | One per AZ |
| Single-AZ RDS by default | Multi-AZ, read replicas, PITR tested regularly |
| JWT in `localStorage` | Short-lived access token + refresh cookie, CSP |
| No email service | SES for confirmations and receipts |
| No antivirus on uploads | S3 event → Lambda → GuardDuty Malware Protection |
| No rate limit per user | WAF + API gateway or app-level quotas |

The parts that are **not** simplified are the ones the course is about: the database constraint, the private network, the IAM boundaries, the presigned upload flow, the Terraform dependency graph, and the deployment pipeline.

!!! note "The honest version"
    You should not run a real rental business on this repo without adding payments, identity verification, insurance, privacy controls, and a security review. The point is to learn how the AWS pieces fit together, not to skip the hard parts of a regulated business.

---

## What you will be able to do

By the end of the curriculum you should be able to:

- Draw the VPC, subnet, route table, and security group layout from memory.
- Explain why the database is in a private subnet and how the API reaches S3 without a public IP.
- Read and change a Terraform root with variables, locals, outputs, and a remote backend.
- Explain the difference between an ALB target group health check and an EC2 status check.
- Trace a presigned S3 upload from the browser to the bucket and back.
- Read a CloudWatch alarm and know which metric is lying to you.
- Run a concurrency test and explain the `23P01` error.
- Deploy a new release without SSH.
- Tear the whole thing down without leaving a $30/month NAT Gateway behind.

---

## The build in five checkpoints

The repository was built in five passes. They map to the chapters:

| Checkpoint | What it contains | Chapters |
|---|---|---|
| A | FastAPI, PostgreSQL, migrations, booking transaction, 47 tests | 3, 4 |
| B | React SPA, Playwright journeys, screenshots | 3 |
| C | Terraform root, bootstrap, deploy scripts, CI workflows | 5–11 |
| D | Documentation, diagrams, labs, quizzes | all |
| E | Long-form article and final QA | article |

If you are following along by building your own version, do them in that order. The database guarantee is much easier to test before you add a load balancer.

---

## The cost conversation

AWS charges for idle infrastructure. The demo's fixed costs are roughly:

| Item | Monthly |
|---|---|
| NAT Gateway | $33 |
| Application Load Balancer | $18 |
| EC2 t3.micro | $8 |
| RDS db.t4g.micro + 20 GB | $14 |
| WAF, CloudFront, S3, CloudWatch, Secrets Manager, Route 53 | $15 |
| **Total** | **≈ $88** |

That is not a disaster, but it is not nothing. The repo includes a budget alarm and a teardown guide for a reason. The cheapest way to learn is to deploy for an afternoon, run the labs, take screenshots, and destroy. The second-cheapest is to leave it running for a week and remember to destroy it.

!!! tip "Free tier is not a plan"
    A new account may cover some of this, but NAT Gateway, ALB, and WAF are not free-tier services. Check the current AWS pricing page before you leave anything running. The budget alarm is a smoke detector, not a fire extinguisher.

---

## How the chapters fit together

```mermaid
flowchart TD
    A[01 Why] --> B[02 Architecture]
    B --> C[03 Local development]
    C --> D[04 Booking guarantee]
    D --> E[05 Networking]
    E --> F[06 Compute]
    F --> G[07 Database]
    G --> H[08 Storage]
    H --> I[09 Security]
    I --> J[10 Observability]
    J --> K[11 Terraform and CI/CD]
    K --> L[12 Failure labs]
    L -.->|revisit| D
```

Chapters 3 and 4 are the foundation. Do not skip them to get to Terraform. If you have never seen an exclusion constraint, the rest of the architecture will look like arbitrary boxes.

Chapters 5–9 build the AWS environment in the order the dependencies resolve: network, compute, database, storage, security. Chapter 10 adds the feedback loop. Chapter 11 makes it repeatable. Chapter 12 breaks it on purpose.

---

## Check yourself

??? question "Why not prevent double booking with a Redis lock?"
    A Redis lock can work, but it adds a second source of truth and a new failure mode: the lock can expire while the first request is still writing, or Redis can be unavailable. The database already serialises writes to the same rows; an exclusion constraint puts the rule where the data lives and survives every API instance.

??? question "Why is the availability check not enough on its own?"
    A check followed by an insert has a race window. Two requests can both see "available" before either writes. The constraint closes the window by rejecting the second write at commit time.

??? question "What does half-open `[start, end)` mean for a rental?"
    The car is occupied from the start date up to, but not including, the end date. A booking ending 6 December and another starting 6 December do not overlap. The customer returning the car on the 6th and the next customer picking it up on the 6th are compatible.

??? question "Which parts of this stack would you change first for a real business?"
    Payments, identity verification, and observability/alerting ownership. The architecture can stay; the compliance and operational surface has to grow.

---

Next: [02 · Architecture](02-architecture.md)
