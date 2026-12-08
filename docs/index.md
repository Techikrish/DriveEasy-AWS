# DriveEasy

**A production-style car rental platform that teaches AWS end to end.**

![DriveEasy home page](assets/screenshots/01-home.png)

This documentation is the companion to the DriveEasy repository. It walks from a local checkout to a deployed, monitored AWS environment, then breaks it on purpose. Every chapter ends with a short quiz, and the hands-on labs begin in chapter 3. The goal is not to memorise service names; it is to understand why the architecture looks the way it does and what breaks when you change it.

---

## Who this is for

You have used a terminal, you can read Python or JavaScript, and you have an AWS account. You may have clicked around the console but never built a VPC from scratch. You want the mental model that makes Terraform plans readable and CloudWatch alarms meaningful.

You do **not** need:

- Kubernetes experience
- A paid AWS support plan
- A domain (optional, but it makes the HTTPS chapter real)
- Prior Terraform experience (chapter 11 explains the file layout and when to extract modules)

---

## What you build

A car rental site with four surfaces:

| Surface | What it does |
|---|---|
| Customer | Search cars by city and dates, view a car, hold it for 15 minutes, confirm, upload documents, manage trips |
| Staff | See every reservation, verify or reject documents, advance a trip from confirmed to active to completed |
| Admin | Add cars, change rates and status, block maintenance windows |
| Operations | Logs, metrics, alarms, dashboard, budget, deployment pipeline |

The application is intentionally small. The hard problem is availability: **the same car must never be double-booked**, even under concurrent requests, retries, and multiple API instances. That problem is solved in PostgreSQL with an exclusion constraint, and it is the spine of the whole course.

---

## The curriculum

| Chapter | Question it answers | Lab |
|---|---|---|
| [01 · Why DriveEasy](chapters/01-why-driveeasy.md) | Why build this, and what will I actually learn? | Map the requirements to AWS services |
| [02 · Architecture](chapters/02-architecture.md) | How do the pieces fit together? | Trace a booking end to end |
| [03 · Local development](chapters/03-local-development.md) | How do I run it without AWS? | Book a car and inspect the database |
| [04 · The booking guarantee](chapters/04-booking-guarantee.md) | How does PostgreSQL prevent double booking? | Race 50 requests |
| [05 · Networking](chapters/05-networking.md) | Why private subnets, NAT, and two AZs? | Prove the database is unreachable from the internet |
| [06 · Compute and the ALB](chapters/06-compute.md) | How does a request reach an EC2 instance? | Kill an instance and watch the ALB recover |
| [07 · RDS and secrets](chapters/07-database.md) | How does the API get a password it never stores? | Rotate a secret and restart the service |
| [08 · S3, uploads, and CloudFront](chapters/08-storage.md) | How do private files get to users safely? | Upload a document with a presigned POST |
| [09 · Security and edge](chapters/09-security.md) | Where are the trust boundaries? | Trigger a WAF rate limit |
| [10 · Observability and cost](chapters/10-observability.md) | How do I know it is healthy, and what does it cost? | Write a Logs Insights query and read the budget |
| [11 · Terraform and CI/CD](chapters/11-terraform-cicd.md) | How do I ship this without long-lived keys? | Run a plan and a rolling deploy |
| [12 · Failure labs](chapters/12-failure-labs.md) | What happens when things break? | Run the ten drills |

Reference pages:

- [API](reference/api.md) — endpoints, payloads, error shapes
- [Costs](reference/costs.md) — line-item estimate and cost controls
- [Troubleshooting](reference/troubleshooting.md) — symptom → cause → fix
- [Teardown](reference/teardown.md) — a clean, complete shutdown

---

## How to use this material

There are three paths:

**The guided course.** Read chapters 1–12 in order. Run the local labs in chapter 3 and 4 before touching AWS. Deploy in chapter 11. Run the failure labs in chapter 12. This is the path the article follows.

**The reference path.** You already know AWS and want the design. Read chapters 2, 4, 5, 8, and 9, then the Terraform root in `infra/`.

**The interview path.** Read chapter 4 until you can explain the exclusion constraint from memory, then chapter 5 until you can draw the subnet diagram on a whiteboard. Those two chapters carry most of the architectural signal.

!!! warning "AWS costs real money"
    The demo costs roughly **$85–$100 per month** if left running, dominated by the NAT Gateway and the Application Load Balancer. Set `alert_email`, keep the budget alarm in place, and follow the [teardown guide](reference/teardown.md) when you finish. Do not leave a lab running for a week because you forgot.

---

## Conventions

- Commands assume a Unix shell and a repository root named `driveeasy`.
- `$` means your shell; do not type it.
- Resource names use the `driveeasy-demo-` prefix. Account IDs appear as `123456789012`.
- Dates use ISO format and half-open ranges: `[start, end)`.
- Money is stored in integer cents. No floats in the pricing path.
- "Staff" means the `staff` or `admin` role. "Admin" means `admin` only.
- Every chapter ends with **Check yourself** answers hidden behind a disclosure.

---

## The one-paragraph version

DriveEasy serves a React SPA from S3 through CloudFront, sends API traffic through WAF to an ALB, runs FastAPI on private EC2 instances in an Auto Scaling group, and stores bookings in private RDS PostgreSQL. Bookings and maintenance share a `car_blocks` table protected by a GiST exclusion constraint, so overlapping reservations are impossible at the database level. Uploads use presigned S3 URLs. Secrets live in Secrets Manager. Terraform builds it; GitHub Actions deploys it with OIDC; CloudWatch and a budget keep it honest.
