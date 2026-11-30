# Deploying DriveEasy

The infrastructure and the application deploy separately. Terraform creates
the VPC, ALB, Auto Scaling group, RDS instance, buckets, CloudFront
distribution, WAF, alarms, and IAM roles. The deploy scripts ship code into
that infrastructure.

## 1. Bootstrap remote state (once)

```bash
cd infra/bootstrap
terraform init
terraform apply -var state_bucket_name=your-unique-state-bucket
```

Copy the `backend_config` output into `infra/envs/demo/backend.tf` using
`infra/envs/demo/backend.tf.example` as the template, then:

```bash
cd infra/envs/demo
terraform init -migrate-state
```

## 2. Apply the environment

```bash
cd infra/envs/demo
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars
terraform init
terraform plan -out tfplan
terraform apply tfplan
```

The apply does not need the application tarball to exist. Instances will fail
their first health check until a release is uploaded, which is expected.

## 3. Deploy the API

```bash
export ARTIFACTS_BUCKET="$(terraform output -raw artifacts_bucket_name)"
export ASG_NAME="$(terraform output -raw autoscaling_group_name)"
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
export WEB_BUCKET="$(terraform output -raw web_bucket_name)"
export DISTRIBUTION_ID="$(aws cloudfront list-distributions \
  --query "DistributionList.Items[?Comment=='driveeasy-demo SPA'].Id" \
  --output text)"
export API_BASE_URL="$(terraform output -raw api_url)"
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
cd infra/envs/demo
terraform destroy
```

Set `db_deletion_protection = false` and `db_skip_final_snapshot = true` in
`terraform.tfvars` before destroying a lab. The S3 buckets are not emptied by
`terraform destroy`; empty them first if you want the buckets removed.

See `docs/reference/teardown.md` for the full checklist, including budget
alarms and resources that outlive a Terraform destroy.
