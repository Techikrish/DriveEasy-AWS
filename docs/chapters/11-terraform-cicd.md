# 11 · Terraform and CI/CD

!!! abstract "Chapter goals"
    Read the module tree, bootstrap remote state, run a plan you can explain, and deploy without SSH or long-lived AWS keys.

---

## The module tree

```text
infra/
  bootstrap/              S3 state bucket + DynamoDB lock table
  modules/
    network/              VPC, subnets, IGW, NAT, routes, endpoints, flow logs
    security_groups/      alb, app, db groups and their rules
    storage/              artifacts, media, documents buckets
    data/                 RDS, subnet group, parameter group, secret
    app/                  ALB, target group, launch template, ASG, IAM, logs
    edge/                 web bucket, OAC, CloudFront
    waf/                  web ACL, managed rules, rate limit, association
    observability/        SNS, 7 alarms, dashboard, budget
    ci/                   GitHub OIDC provider and deploy role
    dns/                  ACM certificates, validation records, aliases
  envs/
    demo/                 wires the modules together
```

Each module has `main.tf`, `variables.tf`, and `outputs.tf`. The environment passes values down; modules do not read each other's state. That keeps the dependency graph explicit and makes a module reusable in a second environment.

The environment is the only place that knows the project name and environment name:

```hcl
locals {
  name = "${var.project}-${var.environment}"
  tags = {
    Project     = "DriveEasy"
    Environment = var.environment
    ManagedBy   = "Terraform"
    Owner       = var.owner
  }
}
```

Every resource name and tag derives from those locals. Change `environment` to `staging` and the whole stack gets a new prefix, a new state key, and a new set of buckets. That is the point of the module boundary.

---

## Remote state

Local state is fine for a solo experiment and dangerous for a team. Two applies can overwrite each other, and the state file contains the database password. The bootstrap module creates:

- An S3 bucket with versioning, encryption, public access blocked, and a policy that denies insecure transport.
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
cd ../envs/demo
cp backend.tf.example backend.tf
# edit bucket and table
terraform init -migrate-state
```

`backend.tf` is intentionally git-ignored. The bucket name contains an account ID or a unique suffix, and hard-coding it in the repository would make the repo environment-specific. The CI workflow writes the backend file from repository variables at runtime.

!!! warning "State is a secret"
    The state contains `random_password.db.result` and the secret version. Restrict the bucket to the Terraform role, enable versioning, and do not paste state into a ticket. If state leaks, rotate the database password and the JWT secret.

### Why DynamoDB locking still matters

S3 alone does not prevent two `terraform apply` runs from racing. The lock table makes the second run wait or fail. With GitHub Actions, two workflows can start at once; the `concurrency` group in the workflow is a second layer of protection.

---

## Variables that matter

All variables have defaults, so a plan works without a `terraform.tfvars`. The ones you should set deliberately:

| Variable | Default | Why you care |
|---|---|---|
| `owner` | `""` | Tags; useful for cost allocation |
| `alert_email` | `""` | Without it, alarms have no subscriber |
| `domain_name` | `""` | Enables ACM, Route 53, HTTPS |
| `github_repo` | `""` | Enables the OIDC deploy role |
| `single_nat_gateway` | `true` | Cheapest; set `false` for AZ resilience |
| `db_multi_az` | `false` | Failover lab requires `true` |
| `enable_flow_logs` | `false` | Useful for the networking lab, adds cost |
| `enable_budget` | `true` | Set `false` if budgets are central |
| `monthly_budget_usd` | `100` | Budget threshold |
| `app_desired_capacity` | `1` | Set `2` to survive an instance loss without downtime |
| `artifact_version` | `latest` | Pin a release for rollback |
| `waf_rate_limit` | `2000` | Requests per 5 minutes per IP |

`terraform.tfvars` is git-ignored. Commit `terraform.tfvars.example`, not the real file.

---

## Plan, apply, destroy

```bash
cd infra/envs/demo
terraform init
terraform fmt -check -recursive ../..
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Read the plan before applying. The resource count is roughly **95–120**, depending on optional features. The first apply takes 15–25 minutes because RDS, CloudFront, and the ALB are slow to create. A plan that wants to replace RDS or CloudFront is a warning sign; read the reason before approving.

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
terraform output cloudwatch_dashboard_name
terraform output github_deploy_role_arn
```

Destroy is the reverse, with two caveats:

1. The S3 buckets are versioned. Old versions and delete markers block deletion. Empty every version first; the teardown guide has the loop.
2. RDS with `deletion_protection = true` or `skip_final_snapshot = false` will stop the destroy. Decide deliberately which protection you want.

---

## CI: three jobs

`.github/workflows/ci.yml` runs on every push to `main` and every pull request:

| Job | What it does |
|---|---|
| `api` | Starts Postgres + object storage, installs the API, lints, runs 47 tests |
| `web` | `npm ci`, typecheck, production build |
| `e2e` | Starts the full stack, seeds data, runs 4 Playwright journeys |

The e2e job depends on `api`, so a broken backend does not waste time on the browser. Playwright installs Chrome with `--with-deps`; the config uses the `chrome` channel. On failure, the report and traces are uploaded as an artifact.

The CI does **not** touch AWS. It proves the application and the database guarantee. Infrastructure validation is a separate workflow.

---

## Terraform workflow

`.github/workflows/terraform.yml` has two jobs:

- **validate** on pull requests: `terraform fmt -check`, `terraform init -backend=false`, `terraform validate`.
- **plan/apply** on manual dispatch: assumes the Terraform role with OIDC, writes `backend.tf` from repository variables, runs `terraform init`, then plan or apply.

The manual gate is deliberate. A pull request should not be able to apply infrastructure just by changing a `.tf` file. The `production` environment can require reviewers.

Required repository configuration:

| Kind | Name | Value |
|---|---|---|
| Secret | `AWS_TERRAFORM_ROLE_ARN` | A role that can manage the stack and the state bucket |
| Variable | `TF_STATE_BUCKET` | Bootstrap output |
| Variable | `TF_LOCK_TABLE` | Bootstrap output |

The role needs more than the deploy role: it creates VPCs, RDS, IAM, CloudFront, and WAF. Scope it to the account and the resources this stack owns. A separate AWS account for the demo is the cleanest boundary.

---

## Deploy workflow

`.github/workflows/deploy.yml` is manual (`workflow_dispatch`) and runs in the `production` environment:

1. Checkout, Node 22.
2. Assume `AWS_DEPLOY_ROLE_ARN` via OIDC.
3. `deploy/deploy_api.sh` builds the tarball, uploads `releases/<version>` and `releases/latest`, and starts an instance refresh.
4. `deploy/deploy_web.sh` builds the SPA, syncs hashed assets, uploads `index.html` with `no-cache`, and invalidates CloudFront.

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

No AWS access keys are stored in GitHub. The role's trust policy is pinned to `repo:<owner>/<repo>:ref:refs/heads/main`, so a pull request from a fork cannot assume it.

---

## The release tarball

`deploy/build_release.sh` creates a deterministic-ish archive:

```bash
tar -czf dist/driveeasy-api.tar.gz \
  app alembic alembic.ini pyproject.toml requirements.txt
```

The launch template downloads `releases/<artifact_version>/driveeasy-api.tar.gz`. The default is `latest`. To roll back:

1. Upload an older tarball under a version key.
2. Set `artifact_version` to that version and apply the launch template change.
3. Start an instance refresh.

Or re-run the deploy workflow with the older version label, which overwrites `latest` and refreshes. The first is slower but auditable; the second is faster but mutates the `latest` pointer. Pick one and document it for your team.

---

## Why no containers?

EC2 + launch template + user data is more visible than ECS for a learner:

- You see the AMI, the instance profile, the security group, and the boot script.
- The instance refresh is a concrete rolling deployment.
- There is no cluster, task definition, or service discovery layer to explain first.

The trade-off is that you manage the OS and the Python runtime. A production team would likely use ECS or a baked AMI. The database guarantee and the network shape are the same either way. The article discusses the migration path.

---

## Lab: a plan you can explain

1. Set `domain_name = ""`, `github_repo = ""`, `enable_budget = false`.
2. Run `terraform plan -out=tfplan`.
3. Count the resources by module:

```bash
terraform show -json tfplan \
  | jq -r '.resource_changes[].address' \
  | cut -d. -f1-2 | sort | uniq -c | sort -rn
```

4. Pick three resources and explain why each exists:
   - `module.network.aws_nat_gateway.this[0]` — egress for private subnets.
   - `module.data.aws_db_instance.this` — the booking database.
   - `module.edge.aws_cloudfront_origin_access_control.web` — lets CloudFront read a private bucket.
5. Change `single_nat_gateway` to `false` and run `terraform plan` again. You should see one new NAT Gateway, one new EIP, and one new route table. That is the cost/availability trade-off made visible.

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

---

## Check yourself

??? question "Why is the Terraform state bucket created by a separate bootstrap module?"
    The state bucket cannot be managed by the state it stores. Bootstrap creates the bucket and lock table once, then the environment uses them as a backend. It is the one unavoidable chicken-and-egg in Terraform.

??? question "Why does the CI workflow not run `terraform apply` on pull requests?"
    A pull request can change infrastructure in ways that are expensive or destructive. Validation is safe; apply requires a human dispatch and an environment with reviewers.

??? question "What does the OIDC `sub` condition protect against?"
    It limits which repository and branch can assume the role. Without it, any GitHub repository could request a token for the provider and try to assume the role.

??? question "Why upload both `releases/<version>` and `releases/latest`?"
    `latest` is what the default launch template reads, so a rolling deploy is one upload. The versioned key keeps an audit trail and allows a pinned rollback by changing `artifact_version`.

??? question "What is the first thing you would change for a second environment?"
    Give it a separate state key, a separate `environment` value, and ideally a separate AWS account. The module tree does not need to change; only the environment wiring and the backend do.

---

Next: [12 · Failure labs](12-failure-labs.md)
