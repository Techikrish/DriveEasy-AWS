# 06 · Compute and the ALB

!!! abstract "Chapter goals"
    Follow a request from the ALB to a FastAPI process, understand what the launch template installs, and replace an instance without SSH.

---

## The components

```mermaid
flowchart LR
    Client -->|HTTPS 443| ALB
    ALB -->|health check /health| TG[Target group]
    ALB -->|HTTP 8000| EC2A[EC2 instance A]
    ALB -->|HTTP 8000| EC2B[EC2 instance B]
    EC2A --> RDS[(RDS)]
    EC2B --> RDS
    ASG[Auto Scaling group] -.->|maintains| EC2A
    ASG -.->|maintains| EC2B
```

| Resource | Purpose |
|---|---|
| `aws_lb` | Internet-facing Application Load Balancer in two public subnets |
| `aws_lb_target_group` | Health checks and routing to instance targets on port 8000 |
| `aws_lb_listener` | HTTP :80, redirects to HTTPS when a certificate exists |
| `aws_lb_listener` | HTTPS :443 with TLS 1.2+ policy |
| `aws_launch_template` | AMI, instance type, IAM profile, security group, 20 GB encrypted gp3, user data |
| `aws_autoscaling_group` | Min 1, desired 1, max 3; ELB health checks; rolling instance refresh |
| `aws_autoscaling_policy` | Target tracking at 60% average CPU |

---

## The request path

1. Route 53 resolves `api.example.com` to the ALB alias.
2. WAF inspects the request (chapter 9).
3. The ALB selects a healthy target. It uses the target group health check, not just the EC2 status check.
4. The target's security group accepts traffic from the ALB security group on port 8000.
5. Uvicorn accepts the connection. The app trusts `X-Forwarded-For` and `X-Forwarded-Proto` because it runs with `--proxy-headers`.
6. FastAPI handles the request and returns JSON.
7. The ALB adds its own access log if enabled; the app writes a JSON line to `/var/log/driveeasy/api.log`.

The ALB has `drop_invalid_header_fields = true` and a 60-second idle timeout. Both are small hardening choices worth copying.

---

## Health checks: three different things

People say "health check" and mean one of three checks:

| Check | Who runs it | What it answers |
|---|---|---|
| EC2 status check | AWS hypervisor | Is the VM and network reachable? |
| ALB target health check | Load balancer | Is the app answering `GET /health` with 200? |
| ASG health check | Auto Scaling | Should this instance be replaced? |

The target group checks `/health` every 15 seconds, with a 5-second timeout, two successes to become healthy, and three failures to become unhealthy. The ASG uses `health_check_type = "ELB"`, so an instance that the ALB marks unhealthy is replaced even if the VM is running.

`/health` is deliberately cheap: it returns 200 without touching the database. That is correct for a liveness check. If it checked the database, a brief RDS hiccup would cause the ASG to terminate every instance at once.

`/ready` is the dependency check: database plus both S3 buckets. It returns 503 when something is down. You can use it for deployment gates or a separate readiness probe, but it should not drive instance replacement.

!!! warning "Do not put `/ready` behind the ALB health check"
    A database failover would mark every instance unhealthy and trigger a replacement storm. Liveness and readiness are different questions. The ALB asks the liveness question.

---

## The launch template

The launch template is the blueprint for every API instance:

```hcl
metadata_options {
  http_endpoint               = "enabled"
  http_tokens                 = "required"   # IMDSv2 only
  http_put_response_hop_limit = 2
}
```

IMDSv2 is required. The hop limit of 2 allows containers or proxies on the instance to reach metadata if you add them later; the default of 1 is often too strict for sidecars. The instance profile supplies AWS credentials, so no keys are on disk.

The root volume is 20 GB gp3, encrypted, deleted on termination. The AMI is the latest Amazon Linux 2023 x86_64. Pinning an AMI ID makes deployments reproducible; using `most_recent` makes them current. The demo chooses current so a fresh account does not fail on a stale AMI.

---

## User data: what happens at boot

The full script is in `infra/user_data.sh.tftpl`. The sequence:

1. Log everything to `/var/log/driveeasy-bootstrap.log` and the system journal.
2. `dnf update`, install Python 3.12, pip, tar, gzip, jq, the CloudWatch agent, and the AWS CLI.
3. Create the `driveeasy` system user and `/opt/driveeasy`.
4. Download `s3://<artifacts>/releases/<version>/driveeasy-api.tar.gz`.
5. Extract it and create a virtualenv.
6. Read the database URL from Secrets Manager.
7. Read the JWT secret from Secrets Manager.
8. Write `/etc/driveeasy/api.env` with mode `0640`, owned by `root:driveeasy`.
9. Write a systemd unit that runs `alembic upgrade head` before starting uvicorn with two workers.
10. Configure the CloudWatch agent to ship `/var/log/driveeasy/api.log`.
11. Enable and start the service.

The important property: **the instance can bootstrap itself from an empty AMI using only its IAM role.** There is no configuration management server, no SSH key, and no secret in the launch template.

A simplified version of the systemd unit:

```ini
[Service]
Type=simple
User=driveeasy
WorkingDirectory=/opt/driveeasy
EnvironmentFile=/etc/driveeasy/api.env
ExecStartPre=/opt/driveeasy/venv/bin/alembic upgrade head
ExecStart=/opt/driveeasy/venv/bin/uvicorn app.main:app \
  --host 0.0.0.0 --port 8000 --workers 2 \
  --proxy-headers --forwarded-allow-ips=*
Restart=always
RestartSec=5
```

`ExecStartPre` runs migrations on every boot. That is convenient for a demo and safe because Alembic is idempotent when the schema is current. In a larger system you would run migrations as a separate deploy step so a bad migration cannot take down every new instance at once.

---

## Why two uvicorn workers?

The instance has two vCPUs on `t3.micro`? Actually `t3.micro` has 2 vCPUs with burstable performance. Two workers give the process some concurrency for blocking database calls. The app uses synchronous SQLAlchemy sessions, so each request holds a worker thread; two processes are a reasonable starting point.

If you switch to async SQLAlchemy, one worker with many tasks may be better. The correct answer depends on the workload; measure it.

---

## Auto Scaling

The ASG starts with one instance and can grow to three. The scaling policy targets 60% average CPU:

```hcl
predefined_metric_type = "ASGAverageCPUUtilization"
target_value           = 60
```

That is a blunt instrument. A booking API is more likely to be limited by database connections than CPU. A production policy would use ALB request count per target or queue depth, and would set a maximum that the database can actually handle. The demo keeps CPU because it is easy to trigger with a load test.

The ASG spans both app subnets. When it scales, new instances land in either AZ. The ALB registers them automatically through the target group.

`health_check_grace_period = 600` gives a new instance ten minutes to boot, install dependencies, run migrations, and start uvicorn before the ALB starts counting failures. That is deliberately generous: `dnf update` and `pip install` are slow on a `t3.micro`. A real image would bake dependencies into the AMI and boot in seconds.

The ASG sets `wait_for_capacity_timeout = "0"`, so Terraform does not fail while the group waits for instances that cannot pass `/health` until the release tarball exists. Upload the release, then start an instance refresh; later applies can restore a finite wait if you want them to block on health.

---

## Deploying a new release

The pipeline does not SSH into instances. It uploads a tarball and asks the ASG to replace them:

```bash
aws s3 cp dist/driveeasy-api.tar.gz \
  s3://$ARTIFACTS_BUCKET/releases/latest/driveeasy-api.tar.gz

aws autoscaling start-instance-refresh \
  --auto-scaling-group-name "$ASG_NAME" \
  --preferences '{"MinHealthyPercentage":50,"InstanceWarmup":120}'
```

With `MinHealthyPercentage: 50` and one desired instance, the ASG launches a replacement before terminating the old one. The ALB keeps sending traffic to the old instance until the new one passes health checks. That is a rolling deployment with a brief period of double capacity.

The launch template uses `version = "$Latest"`, so new instances pick up the current template. The tarball path is `releases/latest` by default; `artifact_version` can pin a specific release for a rollback.

Rollback is the same operation with an older tarball or an older launch template version. There is no blue/green environment, but the instance refresh gives you most of the safety for a fraction of the complexity.

---

## Lab: kill an instance

You need a deployed stack with at least one healthy instance.

1. Watch the target health:

```bash
aws elbv2 describe-target-health \
  --target-group-arn "$(terraform output -raw target_group_arn 2>/dev/null || echo <arn>)" \
  --query 'TargetHealthDescriptions[].TargetHealth.State'
```

If the output is not part of the environment, get the ARN from the console or `terraform state show`.

2. Terminate the instance:

```bash
aws ec2 terminate-instances --instance-ids <instance-id>
```

3. Watch the ASG:

```bash
watch -n 5 'aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$(terraform output -raw autoscaling_group_name)" \
  --query "AutoScalingGroups[0].Instances[].[InstanceId,LifecycleState,HealthStatus]" \
  --output table'
```

Expected sequence:

- The terminated instance leaves the target group.
- The ALB has no healthy target for a short window if the ASG is at desired capacity 1.
- The ASG launches a replacement, bootstraps it, and registers it.
- `/health` returns 200 again.

With `app_desired_capacity = 2`, the ALB keeps serving from the survivor and the user sees no error. That is the lesson: availability is a function of redundancy, not of how fast the replacement boots.

4. Check the bootstrap log on the replacement:

```bash
aws ssm start-session --target <new-instance-id>
sudo tail -50 /var/log/driveeasy-bootstrap.log
```

You should see the S3 download, secret fetch, pip install, migration, and `systemctl start`.

---

## Common mistakes

| Mistake | Symptom | Fix |
|---|---|---|
| Health check path `/ready` | Database blip replaces every instance | Use `/health` for the ALB |
| `health_check_type = "EC2"` | App hangs but instance stays in service | Use `ELB` |
| No `--proxy-headers` | Redirects and logs show the ALB IP | Enable proxy headers |
| User data without `set -e` | Boot continues after a failed step | Use `set -euxo pipefail` |
| Secrets in user data | Secret visible in launch template and logs | Fetch from Secrets Manager |
| Launch template with a stale AMI | New instances fail to install Python 3.12 | Use the latest AL2023 AMI or pin and update deliberately |
| `MinHealthyPercentage: 0` | Rolling deploy can take the service down | Keep at least 50, ideally 100 with 2+ instances |

---

## Check yourself

??? question "Why does the ALB health check use `/health` instead of `/ready`?"
    `/health` answers "is this process alive?" without external dependencies. `/ready` answers "can this process serve useful traffic?" and depends on the database and buckets. Using `/ready` for instance replacement turns a shared dependency failure into a fleet-wide restart.

??? question "What does the ASG do when the ALB marks a target unhealthy?"
    Because `health_check_type = "ELB"`, the ASG considers the instance unhealthy and replaces it. The instance may still be running; the app is what failed.

??? question "Why is the release tarball in S3 instead of baked into the AMI?"
    It keeps the AMI generic and makes deploys fast: upload a tarball and refresh instances. Baking releases into AMIs is a valid alternative (immutable images), but it requires an image pipeline and slower rollouts.

??? question "What happens during an instance refresh with desired capacity 1?"
    The ASG launches a replacement first (`MinHealthyPercentage: 50`), waits for it to pass health checks, then terminates the old one. There is a short period with two instances and no downtime if the new one boots cleanly.

??? question "Where would you put a database migration in a larger system?"
    In a dedicated deploy step before the rolling replacement, with a backward-compatible migration strategy. Running migrations in `ExecStartPre` is convenient for a demo but can cause every new instance to race the same migration.

---

Next: [07 · RDS and secrets](07-database.md)
