# Teardown

The demo is designed to be destroyed. This page is the checklist for doing it cleanly, in the right order, without leaving a NAT Gateway or an RDS snapshot billing in the background.

!!! danger "This deletes data"
    `terraform destroy` removes the database, buckets, logs, and certificates. Take a snapshot or export anything you need first. There is no undo.

---

## Before you destroy

1. **Confirm the account and Region.**

```bash
aws sts get-caller-identity
aws configure get region
```

2. **List what Terraform owns.**

```bash
cd infra/envs/demo
terraform state list | sort
```

3. **Export outputs** in case you need the names later.

```bash
terraform output -json > /tmp/driveeasy-outputs.json
```

4. **Snapshot the database** if you want the data.

```bash
aws rds create-db-snapshot \
  --db-instance-identifier "$(terraform output -raw database_endpoint | cut -d. -f1)" \
  --db-snapshot-identifier "driveeasy-final-$(date +%Y%m%d-%H%M)"
```

Wait for `available` before destroying the instance. A snapshot is independent of the instance, but you want to know it succeeded.

5. **Check for manual resources** created outside Terraform: restored RDS instances, extra snapshots, test EC2 instances, manual EIPs. `terraform destroy` will not remove them.

---

## Empty the versioned buckets

The web, media, documents, and artifacts buckets have versioning enabled. `aws s3 rm --recursive` deletes the current objects but leaves non-current versions and delete markers, which block bucket deletion.

Run this **before** `terraform destroy`:

```bash
cd infra/envs/demo

for bucket in \
  "$(terraform output -raw web_bucket_name)" \
  "$(terraform output -raw media_bucket_name)" \
  "$(terraform output -raw documents_bucket_name)" \
  "$(terraform output -raw artifacts_bucket_name)"; do
  echo "Emptying $bucket"
  aws s3api list-object-versions --bucket "$bucket" --output json \
    | jq -r '(.Versions[]?, .DeleteMarkers[]?) | "\(.Key)\t\(.VersionId)"' \
    | while IFS=$'\t' read -r key version; do
        [ -n "$key" ] || continue
        aws s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version" >/dev/null
      done
done
```

This can take a while for a bucket with many versions. It is idempotent; rerun if it is interrupted.

!!! note "Why not just `--force-destroy`?"
    The AWS provider can delete a non-empty bucket in some configurations, but versioned buckets with delete markers are a common failure. Emptying explicitly is predictable and shows you what is being removed.

---

## Destroy the environment

```bash
cd infra/envs/demo
terraform destroy
```

Type `yes` only after reading the plan. Expect 10–20 minutes. CloudFront, RDS, and the ALB are the slow resources.

If the destroy stops:

| Error | Fix |
|---|---|
| `BucketNotEmpty` | Re-run the empty loop; check for new versions |
| `InvalidParameterCombination: Cannot delete protected DB Instance` | Set `db_deletion_protection = false` and apply, or disable it in the console |
| `DBSnapshotAlreadyExists` / final snapshot | Set `db_skip_final_snapshot = true` for the demo |
| `ResourceInUse` on a security group | A manually created ENI or RDS instance is still using it |
| `Certificate ... in use` | CloudFront is still deleting; wait and retry |
| State lock | Check that no other apply is running; then inspect the lock item |

Do not delete the state bucket while the environment still exists. You will lose the mapping and have to clean up by tag.

---

## Destroy the bootstrap stack

Only after the environment is gone and you are sure you will not need the state:

```bash
cd infra/bootstrap
terraform destroy
```

This removes the state bucket and the lock table. If the state bucket is versioned, empty it first with the same loop.

!!! warning "Keep the state if you might redeploy"
    Recreating the environment is easy; recreating the state of an existing environment is not. If you plan to come back tomorrow, keep the bootstrap stack and the state bucket, and only destroy the environment.

---

## Verify nothing is left

### Tag-based search

Most resources carry `Project=DriveEasy`. Use the Resource Groups console or the CLI:

```bash
aws resourcegroupstaggingapi get-resources \
  --tag-filters Key=Project,Values=DriveEasy \
  --query 'ResourceTagMappingList[].ResourceARN' \
  --output table
```

Some resources (S3 buckets, for example) may not appear in the tagging API immediately. Check the console too.

### The usual suspects

| Resource | How to check |
|---|---|
| NAT Gateway | `aws ec2 describe-nat-gateways --filter Name=state,Values=available` |
| Elastic IP | `aws ec2 describe-addresses` |
| RDS instances | `aws rds describe-db-instances` |
| RDS snapshots | `aws rds describe-db-snapshots --snapshot-type manual` |
| Load balancers | `aws elbv2 describe-load-balancers` |
| Auto Scaling groups | `aws autoscaling describe-auto-scaling-groups` |
| CloudFront | `aws cloudfront list-distributions` |
| WAF | `aws wafv2 list-web-acls --scope REGIONAL` |
| Log groups | `aws logs describe-log-groups --log-group-name-prefix /driveeasy` |
| Secrets | `aws secretsmanager list-secrets` |
| Budgets | `aws budgets describe-budgets --account-id <id>` |
| Route 53 zones | `aws route53 list-hosted-zones` |

### Delete leftovers

```bash
# NAT Gateway (after deleting it, release the EIP)
aws ec2 delete-nat-gateway --nat-gateway-id <nat-id>
aws ec2 release-address --allocation-id <eip-allocation-id>

# Manual RDS instance
aws rds delete-db-instance \
  --db-instance-identifier driveeasy-restore-test \
  --skip-final-snapshot

# Manual snapshot
aws rds delete-db-snapshot --db-snapshot-identifier <snapshot-id>

# Log group
aws logs delete-log-group --log-group-name /driveeasy/demo/api
```

Deleting a NAT Gateway takes a few minutes; the EIP can only be released after the gateway is deleted.

---

## Cost after teardown

| Item | Still billing? |
|---|---|
| NAT Gateway | No, once deleted |
| ALB | No, once deleted |
| EC2 | No, once terminated |
| RDS | No, once deleted |
| EBS volumes | No, if deleted with the instance |
| S3 | No, once buckets are empty and deleted |
| CloudFront | No, once disabled and deleted |
| Route 53 hosted zone | **Yes**, $0.50/month until deleted |
| Domain registration | **Yes**, annual renewal |
| Manual snapshots | **Yes**, storage until deleted |
| CloudWatch log groups | **Yes**, storage until deleted |

The hosted zone is the classic leftover: the stack is gone, but the zone and the domain remain. Delete the zone if you do not plan to use the domain.

---

## Rebuild checklist

If you destroyed and want to start again:

1. Bootstrap the state bucket and lock table (or reuse them).
2. `terraform init` with the backend.
3. Set `terraform.tfvars` from the example.
4. `terraform apply`.
5. Publish the API release and the SPA.
6. Run the smoke test: `/health`, `/ready`, a search, a booking.
7. Re-enable the budget and alarms.

The app data is gone unless you restored a snapshot. The schema is recreated by Alembic on the first instance boot.

---

## A one-page teardown script

Save this outside the repository, fill in the variables, and read it before running:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd infra/envs/demo

# 1. Optional snapshot
# aws rds create-db-snapshot ...

# 2. Empty versioned buckets
for bucket in \
  "$(terraform output -raw web_bucket_name)" \
  "$(terraform output -raw media_bucket_name)" \
  "$(terraform output -raw documents_bucket_name)" \
  "$(terraform output -raw artifacts_bucket_name)"; do
  aws s3api list-object-versions --bucket "$bucket" --output json \
    | jq -r '(.Versions[]?, .DeleteMarkers[]?) | "\(.Key)\t\(.VersionId)"' \
    | while IFS=$'\t' read -r key version; do
        [ -n "$key" ] || continue
        aws s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version" >/dev/null
      done
done

# 3. Destroy
terraform destroy -auto-approve

# 4. Verify
aws resourcegroupstaggingapi get-resources \
  --tag-filters Key=Project,Values=DriveEasy \
  --query 'ResourceTagMappingList[].ResourceARN' \
  --output table
```

`-auto-approve` is convenient and dangerous. Use it only after you have run the plan and know exactly what will be removed.

---

## Check yourself

??? question "Why doesn't `aws s3 rm --recursive` empty a versioned bucket?"
    It deletes the current object versions, but non-current versions and delete markers remain. S3 refuses to delete a bucket that still has any versioned objects.

??? question "Why is the Route 53 hosted zone easy to forget?"
    It is a small monthly charge that is not part of the main stack and is not removed by `terraform destroy` if it was created outside the environment (or if you keep the domain). Check the console after teardown.

??? question "What should you do before destroying if you might need the data?"
    Take an RDS snapshot and export any S3 objects you need. A snapshot survives the instance; the database does not.

??? question "Why keep the bootstrap stack when destroying only the environment?"
    The state bucket and lock table are cheap and let you redeploy without re-importing or recreating state. Destroy them only when you are done with the project.

---

That is the end of the reference. Return to the [curriculum](../index.md) or read the [article](../article.md).
