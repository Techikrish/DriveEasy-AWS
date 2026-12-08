# Costs

!!! warning "Estimates, not a quote"
    AWS prices change by Region and over time. The numbers below are order-of-magnitude estimates for `us-east-1`, calculated from the resource shapes in `infra`. Check the current AWS pricing pages before you rely on them. The goal is to show which decisions dominate the bill, not to predict it to the cent.

---

## The default demo

One NAT Gateway, one ALB, one `t3.micro`, one single-AZ `db.t4g.micro`, four S3 buckets, one CloudFront distribution, one WAF web ACL, seven alarms, two secrets, one hosted zone.

| Service | Assumption | Monthly |
|---|---|---|
| NAT Gateway | 1 gateway, ~10 GB processed | $33 |
| Application Load Balancer | 1 ALB, low LCU | $18 |
| EC2 | 1 × t3.micro, 730 hours | $8 |
| EBS | 20 GB gp3 | $2 |
| RDS | db.t4g.micro, 20 GB gp3, single-AZ | $14 |
| S3 | 4 buckets, ~5 GB, modest requests | $2 |
| CloudFront | ~10 GB transfer, low requests | $2 |
| WAF | 1 ACL + 3 managed rule groups + requests | $6 |
| CloudWatch | ~5 GB logs, 7 alarms, 1 dashboard | $3 |
| Secrets Manager | 2 secrets | $1 |
| Route 53 | 1 hosted zone | $1 |
| **Total** | | **≈ $90/month** |

That is about **$3/day**. A weekend lab costs less than a pizza; a month-long lab costs a dinner for four.

---

## What dominates the bill

```mermaid
pie showData
    title Approximate monthly cost
    "NAT Gateway" : 33
    "ALB" : 18
    "RDS" : 14
    "EC2 + EBS" : 10
    "WAF" : 6
    "CloudWatch" : 3
    "S3 + CloudFront" : 4
    "Secrets + Route 53" : 2
```

The NAT Gateway and ALB are **fixed hourly charges**. They do not care whether anyone uses the app. That is why the cheapest lab is a short one.

Compute and storage are comparatively small at demo scale. A second `t3.micro` adds about $8/month; a second NAT Gateway adds about $33/month. The availability decision is more expensive than the application decision.

---

## Variants

### Two NAT Gateways (production-shaped)

```hcl
single_nat_gateway = false
```

| Change | Monthly delta |
|---|---|
| Second NAT Gateway | +$33 |
| Second EIP | negligible |
| Extra data processing | small at demo traffic |
| **New total** | **≈ $123/month** |

This removes the cross-AZ egress dependency. It is the right choice for production and the wrong choice for a one-afternoon lab.

### Multi-AZ RDS

```hcl
db_multi_az = true
```

RDS roughly doubles: **+$14/month**. Apply takes 10–20 minutes. The failover lab requires it.

### Two API instances

```hcl
app_desired_capacity = 2
```

| Change | Monthly delta |
|---|---|
| Second t3.micro | +$8 |
| ALB LCU | small |
| **New total** | **≈ $98/month** |

Two instances remove the single-instance gap during a rolling deploy or an instance loss. This is the cheapest availability win in the stack.

### Flow logs and WAF logging

| Feature | Cost |
|---|---|
| VPC flow logs to CloudWatch | ingestion + storage, often a few dollars at demo volume |
| WAF logging | ingestion + storage, similar |
| CloudWatch Logs retention | storage; set a finite retention |

Both are deliberately left out of the core configuration because they are diagnostic, not required for the app to run.

### Larger instances

| Change | Monthly delta |
|---|---|
| `t3.small` instead of `t3.micro` | +$8 per instance |
| `db.t4g.small` instead of micro | +$14 |
| 100 GB RDS storage | +$8 vs 20 GB |

Scale only after the metrics say the current size is the bottleneck.

---

## Cost per lab

| Activity | Extra cost | Notes |
|---|---|---|
| Local development | $0 | Postgres and S3-compatible storage run in Docker |
| Deploy + smoke test + destroy in one day | ~$3 | Most of the fixed hourly charges |
| Failure labs over a weekend | ~$6–9 | ALB, NAT, RDS, EC2 for two days |
| Multi-AZ failover lab | +$14/month prorated | Apply, test, revert |
| WAF burst | negligible | Request charges are tiny |
| Backup restore | +$14/month prorated | Delete the restored instance promptly |
| Leaving it running for 30 days | ~$90 | The default trap |

The local stack exists so that most learning costs nothing. Use it for chapters 1–4 and the application tests. Deploy for the AWS-specific chapters, then destroy.

---

## Cost controls in the repo

| Control | Where | What it does |
|---|---|---|
| One NAT by default | `single_nat_gateway = true` | Saves ~$33/month |
| Single-AZ RDS by default | `db_multi_az = false` | Saves ~$14/month |
| One API instance by default | `app_desired_capacity = 1` | Saves ~$8/month |
| S3 gateway endpoint | `network.tf` | Keeps S3 traffic off NAT processing |
| Artifacts lifecycle | `storage.tf` | Expires old releases |
| Log retention | `compute.tf` | Bounds CloudWatch storage |
| Budget | `observability.tf` | Alerts at 80% actual / 100% forecast |
| Teardown guide | `docs/reference/teardown.md` | Removes everything |

!!! warning "A budget does not stop spending"
    AWS Budgets sends notifications. It does not terminate resources unless you configure a budget action. Treat it as a smoke detector, not a circuit breaker.

---

## How to estimate your own bill

1. List the fixed hourly resources: NAT Gateway, ALB, RDS, EC2, EIP.
2. Multiply hourly price × 730.
3. Add storage: EBS, RDS, S3.
4. Add request and data processing: NAT GB, CloudFront GB, WAF requests, CloudWatch ingestion.
5. Add per-resource charges: Secrets Manager per secret, Route 53 per zone, WAF per ACL and rule group.
6. Add a 10–20% buffer for things you forgot.

The [AWS Pricing Calculator](https://calculator.aws/) is the authoritative tool. Build the estimate there with your Region and expected traffic.

---

## Reducing the bill without losing the lesson

- **Destroy when done.** The single biggest lever.
- **Use the local stack for application work.** The database guarantee does not need AWS.
- **Deploy with one NAT and one instance.** Add redundancy only for the labs that need it.
- **Skip the custom domain for the first deploy.** CloudFront and ALB DNS names are free; Route 53 and ACM validation add time, not much money.
- **Leave flow logs and WAF logging off** unless you are debugging them.
- **Use S3 lifecycle rules** for artifacts and old logs.
- **Delete manual snapshots and restored instances** created outside Terraform.
- **Check for orphaned resources** after `terraform destroy`: NAT Gateways, EIPs, RDS snapshots, CloudWatch log groups.

---

## What is not included

- Your domain registration (typically $10–$20/year).
- Data transfer out beyond the estimate.
- Support plan (Business support starts at the greater of $100/month or a percentage of usage).
- A second environment.
- Penetration testing, compliance audits, or a payment provider.
- Engineering time. The most expensive line item is usually the human.

---

## Check yourself

??? question "Why is the NAT Gateway more expensive than the EC2 instance?"
    It has an hourly charge plus data processing, and it is billed whether or not traffic flows. A t3.micro is cheap per hour; a NAT Gateway is not. The same is true of the ALB.

??? question "What is the cheapest way to run the failure labs?"
    Run the application labs locally, deploy once, run the infrastructure labs in a short window, and destroy. Multi-AZ and a second instance only for the labs that require them.

??? question "Why does the budget not guarantee you will not overspend?"
    It notifies; it does not stop resources by default. Only a budget action or a human (or an automated teardown) stops the spend.

??? question "Which cost would you accept first in production?"
    A second API instance and a second NAT Gateway, in that order. They remove single points of failure for a small fixed cost compared with the rest of a production stack.

---

Next: [Troubleshooting](troubleshooting.md)
