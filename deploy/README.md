# Deploying DriveEasy

> New to Terraform? Read [`infra/README.md`](../infra/README.md) first. It maps
> every file and explains the dependency chain before you run a plan.

The infrastructure and the application deploy separately. Terraform creates
the VPC, ALB, Auto Scaling group, RDS instance, buckets, CloudFront
distribution, WAF, alarms, and IAM roles. The deploy scripts ship code into
that infrastructure.

## 1. Bootstrap remote state (once)

Run these from the repository root:

```bash
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap apply -var state_bucket_name=your-unique-state-bucket
```

Copy the `backend_config` output into `infra/backend.tf` using
`infra/backend.tf.example` as the template, then:

```bash
terraform -chdir=infra init -migrate-state
```

## 2. Apply the environment

```bash
cp infra/terraform.tfvars.example infra/terraform.tfvars
# edit infra/terraform.tfvars
terraform -chdir=infra init
terraform -chdir=infra plan -out tfplan
terraform -chdir=infra apply tfplan
```

The apply does not need the application tarball to exist. The ASG is created
with `wait_for_capacity_timeout = "0"` because instances cannot pass `/health`
until step 3 uploads a release. Terraform finishing with unhealthy targets is
expected on the first run; do not destroy the stack. Continue with the deploy.

For the full browser UI, set `domain_name` before this apply. Without it the
API is HTTP-only and the HTTPS SPA is blocked by mixed-content rules. You can
still use the ALB hostname for `curl` smoke tests.

## 3. Deploy the API

Run these from the repository root. `terraform -chdir=infra` reads the outputs
without changing your shell directory.

```bash
export ARTIFACTS_BUCKET="$(terraform -chdir=infra output -raw artifacts_bucket_name)"
export ASG_NAME="$(terraform -chdir=infra output -raw autoscaling_group_name)"
./deploy/deploy_api.sh
```

The script builds `dist/driveeasy-api.tar.gz`, uploads it to
`releases/<git-sha>/` and `releases/latest/`, then starts an Auto Scaling
instance refresh. New instances download the tarball, install dependencies,
read secrets from Secrets Manager, run `alembic upgrade head`, and start
Uvicorn.

To pin a release, set `artifact_version` in `terraform.tfvars` to the same
SHA and apply. The launch template then downloads that exact prefix instead of
`latest`.

## 4. Deploy the web app

```bash
export WEB_BUCKET="$(terraform -chdir=infra output -raw web_bucket_name)"
export DISTRIBUTION_ID="$(terraform -chdir=infra output -raw cloudfront_distribution_id)"
export API_BASE_URL="$(terraform -chdir=infra output -raw api_url)"
./deploy/deploy_web.sh
```

`deploy_web.sh` builds the Vite app, uploads hashed assets with a one-year
cache, uploads `index.html` with `no-store`, and invalidates CloudFront.

## Rollback

The API is immutable by release prefix:

```bash
export VERSION=<previous-git-sha>
export WAIT_FOR_REFRESH=true
./deploy/deploy_api.sh
```

If the previous tarball still exists under `releases/<sha>/`, you can skip the
build and upload and start an instance refresh directly. The web app rolls
back with `git checkout <sha> -- web && ./deploy/deploy_web.sh`.

## Teardown

```bash
terraform -chdir=infra destroy
```

Set `db_deletion_protection = false` and `db_skip_final_snapshot = true` in
`terraform.tfvars` before destroying a lab. Versioned S3 buckets with objects
or delete markers block `terraform destroy`; empty them first if you want the
buckets removed.

See `docs/reference/teardown.md` for the full checklist, including budget
alarms and resources that outlive a Terraform destroy.
