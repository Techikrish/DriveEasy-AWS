# Terraform, one file at a time

This directory is the whole AWS stack. It is deliberately **one root module**,
not a tree of ten modules. A beginner should be able to open a file, see the
resource, and follow the reference to the thing it depends on without jumping
through `variables.tf` → `main.tf` → `outputs.tf` → another module.

If you have used Terraform before: yes, modules are the right tool for a large
organisation with many teams and environments. They are not the right first
tool for learning the graph. Chapter 11 of the docs explains when and how to
extract modules later.

## Read in this order

| File | What it creates | Read it when you want to understand |
|---|---|---|
| `versions.tf` | Terraform and provider pins | Why a plan is reproducible |
| `providers.tf` | AWS connections, default tags | The us-east-1 certificate exception |
| `variables.tf` | Every input, grouped by concern | What you are allowed to change |
| `locals.tf` | Names, tags, ports, CORS origins | Where `driveeasy-demo-*` comes from |
| `network.tf` | VPC, 6 subnets, IGW, NAT, routes, S3 endpoint | The three-tier network |
| `security_groups.tf` | 3 groups and 10 rules | Which tier may talk to which |
| `storage.tf` | 3 private S3 buckets and their guardrails | Where uploads and releases live |
| `database.tf` | RDS PostgreSQL, subnet group, secret | The booking guarantee |
| `compute.tf` | IAM role, launch template, ASG, logs | How an API instance boots |
| `load_balancer.tf` | ALB, target group, listeners | How traffic reaches the app |
| `cdn.tf` | Web bucket, OAC, CloudFront | How the SPA is served privately |
| `dns.tf` | ACM certificates, Route 53 records | The optional HTTPS path |
| `waf.tf` | Web ACL, managed rules, rate limit | What is filtered before the ALB |
| `observability.tf` | SNS, 7 alarms, dashboard, budget | How you know something is wrong |
| `github_oidc.tf` | OIDC provider, deploy role | How CI deploys without keys |
| `outputs.tf` | URLs, bucket names, role ARN | What to copy after apply |
| `user_data.sh.tftpl` | The EC2 boot script | What happens during the first boot |
| `bootstrap/` | State bucket and lock table | The remote-state prerequisite |

You do not need to read every file to deploy. Start with `locals.tf`,
`network.tf`, and `database.tf`; those three explain most of the shape.

## The dependency chain

Terraform builds a graph from references. The important edges are:

```text
variables + locals
        |
        v
   network.tf  --->  security_groups.tf
        |                   |
        v                   v
   database.tf  <------  compute.tf  <------  storage.tf
        |                   |
        |                   v
        |            load_balancer.tf
        |                   |
        v                   v
   outputs.tf  <------  cdn.tf / dns.tf / waf.tf
                            |
                            v
                     observability.tf
```

A concrete path:

1. `aws_vpc.this` exists, so `aws_subnet.app` has a VPC to live in.
2. `aws_subnet.app` exists, so `aws_autoscaling_group.app` has private subnets.
3. `aws_security_group.app` exists, so the ALB can be allowed to reach it.
4. `aws_db_instance.this` exists, so the app can read its address into the
   secret.
5. `aws_lb.this` exists, so WAF has an ARN to protect.
6. `aws_cloudfront_distribution.web` exists, so Route 53 has a target.

If you delete a resource block, `terraform validate` will point at every
reference that broke. That is the graph teaching you.

## Why every resource has a comment

Each block answers four questions:

- **What is this?** The AWS object in plain English.
- **Why does it exist?** The failure or requirement it addresses.
- **What does it depend on?** The reference that creates the edge.
- **What happens if it is wrong?** The symptom you will see.

Comments are not decoration. If you change a resource, update its comment. A
comment that lies is worse than no comment.

## First commands

From this directory:

```bash
terraform init
terraform fmt -check -recursive .
terraform validate
terraform plan -out=tfplan
```

`terraform plan` needs real AWS credentials because it reads data sources such
as the latest Amazon Linux AMI. It does not create anything. Read the plan
before you apply it.

```bash
terraform apply tfplan
terraform output app_url
terraform output api_url
terraform output alb_dns_name
```

The first apply takes 15–25 minutes. RDS, CloudFront, and the ALB are slow.
The EC2 instances will fail their health check until you upload a release;
that is expected. Follow `deploy/README.md` next.

## Where do I change things?

| I want to... | Change this |
|---|---|
| Use a different Region | `aws_region` in `terraform.tfvars` |
| Make the demo cheaper | Keep `single_nat_gateway = true`; keep one instance |
| Survive an AZ failure | `single_nat_gateway = false`, `db_multi_az = true` |
| Survive an instance loss without downtime | `app_desired_capacity = 2` |
| Use my domain and HTTPS | `domain_name` and `hosted_zone_id` |
| Get alarm emails | `alert_email` |
| Enable GitHub Actions deploys | `github_repo = "owner/name"` |
| Pin a release | `artifact_version = "<git-sha>"` |
| Change the API port | `local.app_port`, plus the app config and ALB |
| Change a subnet range | `vpc_cidr` |

If a change touches more than one tier, search the whole repository for the
value before you edit it. Ports and origins are the usual traps.

## Remote state

Local state is fine for a first experiment. It is not fine for a team: it
contains the database password and the JWT key, and two applies can overwrite
each other.

```bash
cd bootstrap
terraform init
terraform apply -var state_bucket_name=driveeasy-terraform-state-<unique>
```

Then, back in this directory:

```bash
cp backend.tf.example backend.tf
# edit the bucket and table names
terraform init -migrate-state
```

`backend.tf` is git-ignored. `bootstrap/` is separate because the bucket that
stores state cannot be managed by the state it stores.

## Cost and teardown

The fixed costs are the NAT Gateway (about $33/month), the ALB (about
$18/month), and RDS (about $12–25/month). CloudFront, S3, and WAF are small at
demo traffic. The budget alarm is a notification, not a hard stop.

```bash
terraform destroy
```

Versioned S3 buckets and a protected RDS instance can block destroy. The full
checklist is in `docs/reference/teardown.md`. Do not leave a demo running
because the destroy failed halfway; fix the blocker and run it again.

## Validation honesty

The configuration is formatted and validated statically in CI. The application
is tested locally against real PostgreSQL and a local S3-compatible store. No
AWS resources are created by the test suite. The first real apply is your
deployment day; treat it as such.
