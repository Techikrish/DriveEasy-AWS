# ---------------------------------------------------------------------------
# Compute: the API instances, their identity, and their boot script
#
# The API runs on EC2 behind an Auto Scaling group. There is no SSH and no
# bastion. A deploy uploads a release tarball and starts an Auto Scaling
# instance refresh, which replaces each instance with one that runs the new
# user data. The instance gets AWS permissions from an IAM role, not from keys
# in the repository. SSM is attached for debugging, not for deploys.
#
# HOW A NEW INSTANCE STARTS
#   1. The launch template selects the AMI, size, disk, security group, and
#      user data.
#   2. user_data.sh.tftpl installs Python, downloads the release tarball from
#      S3, reads secrets, runs migrations, and starts systemd.
#   3. The ALB health check calls /health. The instance joins the target group
#      only after that check passes.
#
# The ALB and target group are in load_balancer.tf. This file owns everything
# that runs behind them.
# ---------------------------------------------------------------------------

# Pick the newest Amazon Linux 2023 x86_64 image owned by Amazon. Using a data
# source means a new apply picks up security updates without hard-coding an
# AMI ID that differs per Region.
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# The JWT signing key. If this leaks, an attacker can mint valid access
# tokens. It is generated once, stored in Secrets Manager, and never written
# to the repository or to user data.
resource "random_password" "jwt" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "app" {
  name                    = "${local.name}/app"
  description             = "DriveEasy application secret (JWT signing key)."
  recovery_window_in_days = 0

  tags = merge(local.tags, { Name = "${local.name}-app-secret" })
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id

  secret_string = jsonencode({
    jwt_secret = random_password.jwt.result
  })
}

# Application logs land here. The CloudWatch agent on each instance tails
# /var/log/driveeasy/api.log and ships it to this group. A finite retention
# prevents a forgotten lab from accumulating logs forever.
resource "aws_cloudwatch_log_group" "api" {
  name              = "/${var.project}/${var.environment}/api"
  retention_in_days = 14

  tags = merge(local.tags, { Component = "api" })
}

# The trust policy that lets EC2 assume the role. Only the EC2 service may
# use it; a human or another AWS service cannot.
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }

    actions = ["sts:AssumeRole"]
  }
}

# The instance role. Every AWS API call made by the app uses temporary
# credentials from this role. There are no access keys on the instance.
resource "aws_iam_role" "app" {
  name               = "${local.name}-app"
  description        = "EC2 role for DriveEasy API instances."
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json

  tags = merge(local.tags, { Component = "api" })
}

# SSM lets you open a shell in the console without a public IP, a bastion, or
# an SSH key. Deploys do not use SSM; they use the Auto Scaling refresh. The
# policy is here so you can debug a failed boot on the instance itself.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# The CloudWatch agent uses this AWS-managed policy to write logs and metrics.
resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# The app's own permissions, written as one policy document so the boundaries
# are easy to review. Each statement answers a specific runtime need.
data "aws_iam_policy_document" "app" {
  # Download release tarballs. Read-only: the app has no reason to overwrite
  # its own releases.
  statement {
    sid    = "ReadReleaseArtifacts"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
    ]

    resources = ["${aws_s3_bucket.artifacts.arn}/*"]
  }

  # Car images are written by the API and read by the browser through
  # presigned URLs.
  statement {
    sid    = "ReadWriteCarImages"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]

    resources = ["${aws_s3_bucket.media.arn}/*"]
  }

  # Booking documents follow the same pattern as car images.
  statement {
    sid    = "ReadWriteBookingDocuments"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]

    resources = ["${aws_s3_bucket.documents.arn}/*"]
  }

  # ListBucket is a bucket-level permission, not an object-level one, so it
  # needs the bucket ARNs rather than the /* ARNs.
  statement {
    sid       = "ListBuckets"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.artifacts.arn, aws_s3_bucket.media.arn, aws_s3_bucket.documents.arn]
  }

  # Read the database URL and the JWT key. Nothing else in Secrets Manager.
  statement {
    sid       = "ReadApplicationSecrets"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.db.arn, aws_secretsmanager_secret.app.arn]
  }

  # Write to the API log group only.
  statement {
    sid       = "WriteApplicationLogs"
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.api.arn}:*"]
  }
}

resource "aws_iam_role_policy" "app" {
  name   = "driveeasy-runtime"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app.json
}

# An instance profile is the wrapper that attaches a role to an EC2 instance.
# The launch template refers to the profile, not the role.
resource "aws_iam_instance_profile" "app" {
  name = "${local.name}-app"
  role = aws_iam_role.app.name

  tags = merge(local.tags, { Component = "api" })
}

# The launch template is the recipe for an instance. Changing it does not
# replace running instances; the Auto Scaling group's instance refresh does
# that in a controlled rolling update.
resource "aws_launch_template" "app" {
  name_prefix   = "${local.name}-app-"
  description   = "DriveEasy API launch template."
  image_id      = data.aws_ami.al2023.id
  instance_type = var.app_instance_type

  iam_instance_profile {
    name = aws_iam_instance_profile.app.name
  }

  # Only the app security group. The instance has no public IP and accepts
  # traffic only from the ALB.
  vpc_security_group_ids = [aws_security_group.app.id]

  # IMDSv2 is required, which blocks the simplest SSRF-to-credentials attack.
  # A hop limit of 2 lets containers on the instance reach the metadata
  # service if you add one later.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
    instance_metadata_tags      = "enabled"
  }

  # An encrypted gp3 root volume. It is deleted with the instance so a
  # replaced instance does not leave a billable orphan.
  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  # The boot script. All values are passed in at plan time; no secret is
  # embedded here. The script fetches secrets at boot through the IAM role.
  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", {
    aws_region         = var.aws_region
    environment        = var.environment
    artifacts_bucket   = aws_s3_bucket.artifacts.id
    artifact_version   = var.artifact_version
    db_secret_arn      = aws_secretsmanager_secret.db.arn
    app_secret_arn     = aws_secretsmanager_secret.app.arn
    media_bucket       = aws_s3_bucket.media.id
    documents_bucket   = aws_s3_bucket.documents.id
    app_port           = local.app_port
    cors_origins_json  = jsonencode(local.cors_origins)
    log_group_name     = aws_cloudwatch_log_group.api.name
    log_retention_days = aws_cloudwatch_log_group.api.retention_in_days

    # /health and /ready report this value. Pin artifact_version to a git SHA
    # to make the running release identifiable; `latest` is honest but not
    # unique.
    git_commit = var.artifact_version
  }))

  tag_specifications {
    resource_type = "instance"

    tags = merge(local.tags, {
      Name      = "${local.name}-app"
      Component = "api"
    })
  }

  tag_specifications {
    resource_type = "volume"

    tags = merge(local.tags, {
      Name      = "${local.name}-app-volume"
      Component = "api"
    })
  }

  tags = merge(local.tags, { Component = "api" })

  # Wait for the role policies to exist before an instance can use them.
  # Without this, a fast launch can boot before S3 and Secrets Manager access
  # is attached, and the boot script fails on its first download.
  depends_on = [
    aws_iam_role_policy.app,
    aws_iam_role_policy_attachment.ssm,
    aws_iam_role_policy_attachment.cloudwatch_agent,
  ]
}

# The Auto Scaling group keeps the desired number of instances alive across
# the private app subnets. If an instance fails its ELB health check, the ASG
# replaces it.
resource "aws_autoscaling_group" "app" {
  name                = "${local.name}-app"
  vpc_zone_identifier = aws_subnet.app[*].id
  target_group_arns   = [aws_lb_target_group.api.arn]

  # min = desired keeps the lab at exactly one instance until CPU pressure
  # makes it scale out. max caps the bill.
  min_size         = var.app_desired_capacity
  max_size         = var.app_max_size
  desired_capacity = var.app_desired_capacity

  # ELB health checks are stricter than EC2 status checks: they prove the app
  # answers /health, not just that the VM is running. The grace period must
  # cover the first boot (package install, pip install, and migrations), so it
  # is deliberately generous for a t3.micro.
  health_check_type         = "ELB"
  health_check_grace_period = 600

  # Do not make the first apply wait for healthy targets. The release tarball
  # is uploaded by deploy/deploy_api.sh after the bucket exists, so instances
  # created by the first apply cannot pass /health yet. Terraform creates the
  # group; the deploy script uploads the release and starts an instance
  # refresh. Later applies can wait by changing this to "10m".
  wait_for_capacity_timeout = "0"
  force_delete              = true

  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }

  # A rolling refresh replaces instances in batches instead of killing them
  # all at once. With one instance the batch is one, so there is a short
  # outage; set app_desired_capacity = 2 to make it seamless.
  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 50
      instance_warmup        = 120
    }
  }

  tag {
    key                 = "Name"
    value               = "${local.name}-app"
    propagate_at_launch = true
  }

  tag {
    key                 = "Project"
    value               = "DriveEasy"
    propagate_at_launch = true
  }

  tag {
    key                 = "Environment"
    value               = var.environment
    propagate_at_launch = true
  }

  # No create_before_destroy here: the ASG name is fixed, and AWS will not let
  # a replacement use the same name while the old group exists. Terraform
  # destroys and recreates the group if a change requires replacement. That is
  # acceptable for a demo and avoids a name collision that looks like a bug.
}

# Target tracking keeps average CPU near 60%. When it stays above the target,
# the ASG adds an instance up to app_max_size. This is a simple, predictable
# policy; a production system might scale on request count or queue depth.
resource "aws_autoscaling_policy" "cpu" {
  name                   = "${local.name}-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value = 60
  }
}
