# ---------------------------------------------------------------------------
# Optional GitHub Actions deploy role
#
# The deploy workflow needs AWS permissions, but storing an access key in a
# GitHub secret is a long-lived credential that can leak. OIDC is better:
# GitHub signs a short-lived token, AWS verifies it, and the workflow assumes
# a role for the duration of the job.
#
# THE TRUST POLICY IS THE SECURITY BOUNDARY
# The role can be assumed only when all of these are true:
#   - the token comes from GitHub's OIDC provider
#   - the audience is sts.amazonaws.com
#   - the subject is repo:<your-repo>:ref:refs/heads/main
#
# A pull request from a fork, a different repository, or a feature branch
# cannot assume the role. That is why the subject condition is not optional.
#
# Set `github_repo = "owner/name"` to enable this file. Leave it empty to skip
# the role entirely.
# ---------------------------------------------------------------------------

locals {
  ci_enabled = var.github_repo != ""

  # If the account already has the GitHub provider, set
  # `create_oidc_provider = false` and we read the existing one instead of
  # creating a duplicate.
  github_oidc_provider_arn = local.ci_enabled ? (
    var.create_oidc_provider
    ? aws_iam_openid_connect_provider.github[0].arn
    : data.aws_iam_openid_connect_provider.github[0].arn
  ) : null
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.ci_enabled && var.create_oidc_provider ? 1 : 0

  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]

  tags = local.tags
}

data "aws_iam_openid_connect_provider" "github" {
  count = local.ci_enabled && !var.create_oidc_provider ? 1 : 0

  url = "https://token.actions.githubusercontent.com"
}

# The role's trust policy. This is the document AWS evaluates when GitHub
# asks for temporary credentials.
data "aws_iam_policy_document" "github_assume" {
  count = local.ci_enabled ? 1 : 0

  statement {
    effect = "Allow"

    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_provider_arn]
    }

    actions = ["sts:AssumeRoleWithWebIdentity"]

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repo}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  count = local.ci_enabled ? 1 : 0

  name               = "${local.name}-github-deploy"
  description        = "Short-lived GitHub Actions role for DriveEasy deploys."
  assume_role_policy = data.aws_iam_policy_document.github_assume[0].json

  tags = local.tags
}

# The deploy role can do three things: update the SPA bucket, upload an API
# release, and invalidate CloudFront and roll the Auto Scaling group. It cannot
# read the database secret or change networking.
data "aws_iam_policy_document" "github_deploy" {
  count = local.ci_enabled ? 1 : 0

  statement {
    sid       = "UploadSpa"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.web.arn}/*"]
  }

  statement {
    sid       = "ListSpaBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.web.arn]
  }

  statement {
    sid       = "UploadApiRelease"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/releases/*"]
  }

  statement {
    sid       = "InvalidateCloudFront"
    effect    = "Allow"
    actions   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
    resources = ["arn:aws:cloudfront::${data.aws_caller_identity.current.account_id}:distribution/${aws_cloudfront_distribution.web.id}"]
  }

  statement {
    sid       = "StartRollingRefresh"
    effect    = "Allow"
    actions   = ["autoscaling:StartInstanceRefresh", "autoscaling:DescribeInstanceRefreshes"]
    resources = ["*"]
  }

  # Include state access only when the state bucket and lock table were
  # supplied. Without these, the Terraform workflow needs a separate role.
  dynamic "statement" {
    for_each = var.terraform_state_bucket == "" ? [] : [1]

    content {
      sid       = "TerraformState"
      effect    = "Allow"
      actions   = ["s3:ListBucket", "s3:GetObject", "s3:PutObject"]
      resources = ["arn:aws:s3:::${var.terraform_state_bucket}", "arn:aws:s3:::${var.terraform_state_bucket}/*"]
    }
  }

  dynamic "statement" {
    for_each = var.terraform_lock_table == "" ? [] : [1]

    content {
      sid       = "TerraformLock"
      effect    = "Allow"
      actions   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem"]
      resources = ["arn:aws:dynamodb:${var.aws_region}:${data.aws_caller_identity.current.account_id}:table/${var.terraform_lock_table}"]
    }
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  count = local.ci_enabled ? 1 : 0

  name   = "deploy"
  role   = aws_iam_role.github_deploy[0].id
  policy = data.aws_iam_policy_document.github_deploy[0].json
}
