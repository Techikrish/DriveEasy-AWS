# 11 · Terraform and CI/CD

!!! abstract "Chapter goals"
    Read the Terraform root in a sensible order, explain what each resource is for, bootstrap remote state, run a plan you can defend, and deploy without SSH or long-lived AWS keys.

---

## Why one root instead of ten modules

Most production Terraform is split into modules. This project deliberately is
not, for one reason: **modules hide the graph while you are still learning the
graph.**

With modules, a beginner has to follow this trail to answer "why does the ALB
have this security group?":

```text
environment -> module.app input -> modules/app/main.tf
            -> module.security_groups output -> modules/security_groups/main.tf
```

With one root, the answer is in the file:

```hcl
security_groups = [aws_security_group.alb.id]
```

That is not an argument against modules. It is an argument about **when** to
introduce them. The last section of this chapter shows the signals that mean
"extract a module now".

---

## The file map

```text
infra/
  versions.tf          Terraform and provider pins
  providers.tf         AWS connections and default tags
  variables.tf         every input, grouped by concern
  locals.tf            names, tags, ports, CORS origins
  network.tf           VPC, subnets, IGW, NAT, routes, S3 gateway endpoint
  security_groups.tf   3 groups and 10 traffic rules
  storage.tf           3 private S3 buckets and their guardrails
  database.tf          RDS PostgreSQL, subnet group, secret
  compute.tf           IAM role, launch template, ASG, logs, scaling
  load_balancer.tf     ALB, target group, HTTP/HTTPS listeners
  cdn.tf               web bucket, OAC, CloudFront, placeholder
  dns.tf               ACM certificates, validation records, aliases
  waf.tf               web ACL, managed rules, rate limit, association
  observability.tf     SNS, 7 alarms, dashboard, budget
  github_oidc.tf       OIDC provider and deploy role
  outputs.tf           URLs, bucket names, role ARN
  user_data.sh.tftpl   the EC2 boot script
  bootstrap/           state bucket + lock table, with its own local state
```

Every file has a header that says what it owns and why. Every resource block
has a comment above it. Read `infra/README.md` in the repository for the
same map with "read this when you want to understand..." notes.

---

## Read it in dependency order

Terraform does not care about file order; it builds a graph from references.
Humans do care. This is the order that makes the graph obvious:

1. **`variables.tf` and `locals.tf`.** What can change, and where the names
   come from.
2. **`network.tf`.** The VPC and subnets everything else lives in.
3. **`security_groups.tf`.** The traffic matrix between tiers.
4. **`database.tf`.** The private data tier and its secret.
5. **`storage.tf`.** The buckets the app reads and writes.
6. **`compute.tf`.** The IAM role, launch template, and instances.
7. **`load_balancer.tf`.** The public entry point.
8. **`cdn.tf` and `dns.tf`.** The static site and optional HTTPS.
9. **`waf.tf` and `observability.tf`.** Protection and feedback.
10. **`github_oidc.tf`.** Delivery.

### One concrete path

Follow a single reference chain from the database to the internet:

```text
aws_db_subnet_group.this
  uses aws_subnet.data[*].id          (network.tf)
  used by aws_db_instance.this        (database.tf)
  reachable from aws_security_group.db (security_groups.tf)
  which accepts traffic from aws_security_group.app
  which is attached to aws_launch_template.app (compute.tf)
  which is used by aws_autoscaling_group.app
  which registers with aws_lb_target_group.api (load_balancer.tf)
  which receives traffic from aws_lb.this
  which is protected by aws_wafv2_web_acl.this (waf.tf)
```

If you can explain that chain, you can explain the stack. Everything else is
detail.

---

## Names and tags come from two locals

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

Every resource name and `Name` tag derives from `local.name`. Change
`environment` to `staging` and the whole stack gets a new prefix and a new set
of bucket names. The backend key is not derived from the variable: point a
second environment at a different key or state bucket, or the two environments
will share one state file. That is why the value is a local, not a literal
repeated in twenty files.

`providers.tf` applies `local.tags` through `default_tags`, so you do not have
to merge the same map into every resource. A resource can still add `Name` or
`Component` on top.

---

## The comment convention

Each resource follows the same pattern:

```hcl
# What it is, in plain English.
# Why it exists: the failure or requirement it addresses.
# What it depends on, when the reference is not obvious.
# What happens if it is wrong: the symptom a learner will see.
resource "aws_db_instance" "this" {
  # ...
}
```

That last line matters. "The instance cannot reach S3" is more useful than a
paragraph about S3's architecture. When you change a resource, change its
comment in the same commit. A stale comment is worse than no comment.

---

## Remote state

Local state is fine for a solo experiment and dangerous for a team. Two applies
can overwrite each other, and the state file contains the database password
and the JWT key. Bootstrap creates:

- An S3 bucket with versioning, encryption, public access blocked, and a policy
  that denies plain HTTP.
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

`backend.tf` is intentionally git-ignored. The bucket name contains an account
ID, and hard-coding it in the repository would tie the repo to one account.
The GitHub Actions workflow writes the backend block from repository variables
at runtime.

!!! warning "State is a secret"
    The state contains `random_password.db.result` and the secret version. Restrict the bucket to the Terraform role, enable versioning, and do not paste state into a ticket. If state leaks, rotate the database password and the JWT secret.

### Why DynamoDB locking still matters

S3 alone does not prevent two `terraform apply` runs from racing. The lock
table makes the second run wait or fail. With GitHub Actions, two workflows can
start at once; the `concurrency` group in the workflow is a second layer of
protection.

---

## Variables that matter

All variables have defaults, so a plan works without a `terraform.tfvars`. The
ones you should set deliberately:

| Variable | Default | Why you care |
|---|---|---|
| `owner` | `""` | Tags; useful for cost allocation |
| `alert_email` | `""` | Without it, alarms have no subscriber |
| `domain_name` | `""` | Enables ACM, Route 53, HTTPS |
| `github_repo` | `""` | Enables the OIDC deploy role |
| `single_nat_gateway` | `true` | Cheapest; set `false` for AZ resilience |
| `db_multi_az` | `false` | Failover lab requires `true` |
| `db_deletion_protection` | `false` | Set `true` before real data |
| `db_skip_final_snapshot` | `true` | Set `false` before real data |
| `monthly_budget_usd` | `100` | Budget threshold |
| `app_desired_capacity` | `1` | Set `2` to survive an instance loss without downtime |
| `artifact_version` | `latest` | Pin a release for rollback |
| `waf_rate_limit` | `2000` | Requests per 5 minutes per IP |

`terraform.tfvars` is git-ignored. Commit `terraform.tfvars.example`, not the
real file. The example is commented with the same "why you care" notes.

---

## Plan, apply, destroy

```bash
cd infra
terraform init
terraform fmt -check -recursive .
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Read the plan before applying. The resource count is roughly **100**,
depending on optional features. The first apply takes 15–25 minutes because
RDS, CloudFront, and the ALB are slow to create. A plan that wants to replace
RDS or CloudFront is a warning sign; read the reason before approving.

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
terraform output cloudfront_distribution_id
terraform output target_group_arn
terraform output cloudwatch_dashboard_name
terraform output github_deploy_role_arn
```

Destroy is the reverse, with two caveats:

1. The S3 buckets are versioned. Old versions and delete markers block
   deletion. Empty every version first; the teardown guide has the loop.
2. RDS with `db_deletion_protection = true` or
   `db_skip_final_snapshot = false` will stop the destroy. Decide deliberately
   which protection you want.

---

## CI: three jobs

`.github/workflows/ci.yml` runs on every push to `main` and every pull request:

| Job | What it does |
|---|---|
| `api` | Starts PostgreSQL + S3-compatible storage, installs the API, lints, runs 47 tests |
| `web` | `npm ci`, typecheck, production build |
| `e2e` | Starts the full stack, seeds data, runs 4 Playwright journeys |

The e2e job depends on `api`, so a broken backend does not waste time on the
browser. Playwright installs Chrome with `--with-deps`; the config uses the
`chrome` channel. On failure, the report and traces are uploaded as an
artifact.

The CI does **not** touch AWS. It proves the application and the database
guarantee. Infrastructure validation is a separate workflow.

---

## Terraform workflow

`.github/workflows/terraform.yml` has two jobs:

- **validate** on pull requests: `terraform fmt -check`, `terraform init
  -backend=false`, `terraform validate`, all in `infra/`.
- **plan/apply** on manual dispatch: assumes the Terraform role with OIDC,
  writes `backend.tf` from repository variables, runs `terraform init`, then
  plan or apply.

The manual gate is deliberate. A pull request should not be able to apply
infrastructure just by changing a `.tf` file. The `production` environment can
require reviewers.

Required repository configuration:

| Kind | Name | Value |
|---|---|---|
| Secret | `AWS_TERRAFORM_ROLE_ARN` | A role that can manage the stack and the state bucket |
| Variable | `TF_STATE_BUCKET` | Bootstrap output |
| Variable | `TF_LOCK_TABLE` | Bootstrap output |

The role needs more than the deploy role: it creates VPCs, RDS, IAM,
CloudFront, and WAF. Scope it to the account and the resources this stack
owns. A separate AWS account for the demo is the cleanest boundary.

---

## Deploy workflow

`.github/workflows/deploy.yml` is manual (`workflow_dispatch`) and runs in the
`production` environment:

1. Checkout, Node 22.
2. Assume `AWS_DEPLOY_ROLE_ARN` via OIDC.
3. `deploy/deploy_api.sh` builds the tarball, uploads `releases/<version>` and
   `releases/latest`, and starts an instance refresh.
4. `deploy/deploy_web.sh` builds the SPA, syncs hashed assets, uploads
   `index.html` with `no-cache`, and invalidates CloudFront.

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

No AWS access keys are stored in GitHub. The role's trust policy is pinned to
`repo:<owner>/<repo>:ref:refs/heads/main`, so a pull request from a fork cannot
assume it.

---

## The release tarball

`deploy/build_release.sh` creates a deterministic-ish archive:

```bash
tar -czf dist/driveeasy-api.tar.gz \
  app alembic alembic.ini pyproject.toml requirements.txt
```

The launch template downloads `releases/<artifact_version>/driveeasy-api.tar.gz`.
The default is `latest`. To roll back:

1. Upload an older tarball under a version key.
2. Set `artifact_version` to that version and apply the launch template change.
3. Start an instance refresh.

Or re-run the deploy workflow with the older version label, which overwrites
`latest` and refreshes. The first is slower but auditable; the second is faster
but mutates the `latest` pointer. Pick one and document it for your team.

---

## Why no containers?

EC2 + launch template + user data is more visible than ECS for a learner:

- You see the AMI, the instance profile, the security group, and the boot
  script.
- The instance refresh is a concrete rolling deployment.
- There is no cluster, task definition, or service discovery layer to explain
  first.

The trade-off is that you manage the OS and the Python runtime. A production
team would likely use ECS or a baked AMI. The database guarantee and the
network shape are the same either way. The article discusses the migration
path.

---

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
   - `aws_cloudfront_origin_access_control.web` — lets CloudFront read a
     private bucket.
5. Change `single_nat_gateway` to `false` and run `terraform plan` again. You
   should see one new NAT Gateway, one new EIP, and one new route table. That
   is the cost/availability trade-off made visible.

!!! tip "A stronger exercise"
    Pick any resource address from the plan and write the chain of references
    that produced it. If you can do that for `aws_db_instance.this`, you
    understand the network, security groups, and secrets well enough to
    operate this stack.

---

## When to extract modules

Extract a module when at least one of these is true:

- You need a **second environment** with the same shape and different values.
- Another team needs the same network or database pattern.
- A file has grown past the point where one person can review it in a sitting.
- You want to test a piece of infrastructure independently.

The usual first extraction is `network` because it has a clean input
(`cidr_block`, `az_count`) and a clean output (`vpc_id`, subnet IDs). The
second is `database`, because RDS and its secret belong together.

Do not extract a module just to make the tree look professional. Modules add
inputs, outputs, provider constraints, and state addresses. Move resources
with `terraform state mv` when you refactor, and test the plan before applying.
The `moved` block is the modern, reviewable way to record the move in code.

---

## Common mistakes

| Mistake | Symptom | Fix |
|---|---|---|
| Committing `backend.tf` with a real bucket | Repo tied to one account; leaks account ID | Use `backend.tf.example` and generate at deploy time |
| Local state in a team | Lost updates, no locking | Bootstrap S3 + DynamoDB |
| `terraform apply` without reading the plan | Surprise replacement of RDS or CloudFront | Always `-out` and inspect |
| Broad Terraform role | One compromise owns the account | Separate account, scoped role, MFA |
| `github_repo` typo | OIDC `sub` never matches | Check the exact `owner/repo` |
| Deploy role can `s3:*` | A workflow bug can delete data | Scope to the web and artifacts prefixes |
| No `concurrency` group | Two deploys race the ASG | Serialize deploys |
| Forgetting to empty versioned buckets | `terraform destroy` fails | Run the teardown loop first |
| Editing a generated file | Next apply overwrites it | Change the `.tf` source, not the AWS console |

---

## Check yourself

??? question "Why does the bootstrap stack have its own local state?"
    The state bucket cannot be managed by the state it stores. Bootstrap creates the bucket and lock table once; the main stack then uses them as a backend. It is the one unavoidable chicken-and-egg in Terraform.

??? question "Why does the ALB certificate live in the workload Region but the CloudFront certificate live in us-east-1?"
    CloudFront is a global service and only accepts certificates from us-east-1. The ALB is regional and accepts a certificate from its own Region. That is why `providers.tf` has a second, aliased provider.

??? question "Why does the CI workflow not run `terraform apply` on pull requests?"
    A pull request can change infrastructure in ways that are expensive or destructive. Validation is safe; apply requires a human dispatch and an environment with reviewers.

??? question "What does the OIDC `sub` condition protect against?"
    It limits which repository and branch can assume the role. Without it, any GitHub repository could request a token for the provider and try to assume the role.

??? question "Why upload both `releases/<version>` and `releases/latest`?"
    `latest` is what the default launch template reads, so a rolling deploy is one upload. The versioned key keeps an audit trail and allows a pinned rollback by changing `artifact_version`.

??? question "What is the first thing you would change for a second environment?"
    Give it a separate state key, a separate `environment` value, and ideally a separate AWS account. The file layout does not need to change; the locals and variables do the naming. Extract a module only when the duplication becomes painful.

---

Next: [12 · Failure labs](12-failure-labs.md)
