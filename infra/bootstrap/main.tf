# ---------------------------------------------------------------------------
# Bootstrap: the bucket that stores Terraform state
#
# WHY THIS IS SEPARATE
# The main stack stores its state in S3. That bucket cannot be created by the
# state it stores, so it needs its own tiny configuration and its own local
# state. Run this once per account, then leave it alone.
#
# WHAT IT CREATES
#   - an S3 bucket with versioning, encryption, and public access blocked
#   - a policy that rejects plain HTTP
#   - a DynamoDB table that prevents two applies from running at once
#
# COST
# Pennies per month. State files are small; the lock table is on-demand.
# Do not delete this bucket while the main stack still exists.
# ---------------------------------------------------------------------------

terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "aws_region" {
  description = "Region for the state bucket and lock table."
  type        = string
  default     = "us-east-1"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for Terraform state."
  type        = string
}

variable "lock_table_name" {
  description = "DynamoDB table used for Terraform state locking."
  type        = string
  default     = "driveeasy-terraform-locks"
}

variable "tags" {
  description = "Tags applied to bootstrap resources."
  type        = map(string)
  default = {
    Project   = "DriveEasy"
    ManagedBy = "Terraform"
    Purpose   = "terraform-state"
  }
}

provider "aws" {
  region = var.aws_region
}

# The state bucket. S3 names are global, so pick a name with your account ID
# or another unique suffix.
resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket_name
  tags   = var.tags
}

# State contains resource attributes, including generated passwords. Public
# access must be impossible, not merely unlikely.
resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Disable ACLs. The bucket owner owns every state object.
resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Versioning is the safety net for a corrupted or overwritten state file. You
# can restore a previous version instead of reconstructing the stack.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Encrypt state at rest with S3-managed keys.
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Keep 90 days of old state versions, then expire them. Abort incomplete
# multipart uploads so a failed upload does not linger forever.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 90
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# Reject any state request that is not using HTTPS.
data "aws_iam_policy_document" "deny_insecure_transport" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      "arn:aws:s3:::${aws_s3_bucket.state.id}",
      "arn:aws:s3:::${aws_s3_bucket.state.id}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.deny_insecure_transport.json
}

# Terraform's S3 backend writes a lock object to this table before a plan or
# apply. A second run sees the lock and waits or fails instead of racing.
# Pay-per-request means an idle lab costs nothing.
resource "aws_dynamodb_table" "locks" {
  name         = var.lock_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  server_side_encryption {
    enabled = true
  }

  point_in_time_recovery {
    enabled = true
  }

  tags = var.tags
}
