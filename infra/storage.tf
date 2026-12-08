# ---------------------------------------------------------------------------
# S3: three private buckets with three different jobs
#
#   artifacts  API release tarballs. Read by EC2, written by CI.
#   media      Car images. Uploaded and read through presigned URLs.
#   documents  Booking documents. Uploaded and read through presigned URLs.
#
# None of these buckets is public. The browser never gets an S3 URL; the API
# signs a short-lived URL after checking who owns the booking. CloudFront has
# its own bucket in cdn.tf and does not use any of these.
#
# The account ID suffix keeps bucket names globally unique. S3 names are
# shared across every AWS account, so `driveeasy-demo-media` alone would
# collide on the first deploy by someone else.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

locals {
  bucket_names = {
    artifacts = "${local.name}-artifacts-${data.aws_caller_identity.current.account_id}"
    media     = "${local.name}-media-${data.aws_caller_identity.current.account_id}"
    documents = "${local.name}-documents-${data.aws_caller_identity.current.account_id}"
  }

  # Used by the shared guardrails below. Keeping the IDs in a map lets one
  # resource block manage all three buckets without repeating itself.
  bucket_ids = {
    artifacts = aws_s3_bucket.artifacts.id
    media     = aws_s3_bucket.media.id
    documents = aws_s3_bucket.documents.id
  }
}

# The release bucket. Instances download `releases/<version>/driveeasy-api.tar.gz`
# from here at boot; the deploy workflow uploads it.
resource "aws_s3_bucket" "artifacts" {
  bucket = local.bucket_names.artifacts

  tags = merge(local.tags, {
    Name    = local.bucket_names.artifacts
    Purpose = "deploy-artifacts"
  })
}

# Car images. The API writes metadata to PostgreSQL and the object to S3.
resource "aws_s3_bucket" "media" {
  bucket = local.bucket_names.media

  tags = merge(local.tags, {
    Name    = local.bucket_names.media
    Purpose = "car-images"
  })
}

# Booking documents: licences and insurance files uploaded by customers.
resource "aws_s3_bucket" "documents" {
  bucket = local.bucket_names.documents

  tags = merge(local.tags, {
    Name    = local.bucket_names.documents
    Purpose = "booking-documents"
  })
}

# Block every path to public access: new ACLs, bucket policies, and existing
# public objects. This is the single most important S3 setting in the stack.
# `for_each` runs the same block once per bucket in the map.
resource "aws_s3_bucket_public_access_block" "this" {
  for_each = local.bucket_ids

  bucket                  = each.value
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# BucketOwnerEnforced disables ACLs entirely. The bucket owner owns every
# object, so a presigned upload cannot be made public with an ACL.
resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = local.bucket_ids

  bucket = each.value

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Versioning keeps overwritten and deleted objects recoverable. It is also
# why teardown must delete old versions, not just the current object.
resource "aws_s3_bucket_versioning" "this" {
  for_each = local.bucket_ids

  bucket = each.value

  versioning_configuration {
    status = "Enabled"
  }
}

# Encrypt every object at rest with S3-managed keys (AES256). No KMS key to
# create, pay for, or rotate. A regulated workload might choose SSE-KMS.
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.bucket_ids

  bucket = each.value

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Reject any request that is not using HTTPS. Public access is already
# blocked, but this also protects data in transit inside AWS.
data "aws_iam_policy_document" "deny_insecure_transport" {
  for_each = local.bucket_names

  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      "arn:aws:s3:::${each.value}",
      "arn:aws:s3:::${each.value}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  for_each = local.bucket_ids

  bucket = each.value
  policy = data.aws_iam_policy_document.deny_insecure_transport[each.key].json
}

# Release tarballs are disposable after a while. This rule aborts incomplete
# multipart uploads and expires old versions so the bucket does not grow
# forever. Media and documents are deliberately not expired automatically:
# they belong to bookings and may be needed for support or disputes.
resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    id     = "clean-up-old-releases"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}

# Browsers upload directly to S3 with a presigned URL, so S3 must answer the
# CORS preflight. The allowed origin is the SPA hostname, not `*`.
resource "aws_s3_bucket_cors_configuration" "media" {
  bucket = aws_s3_bucket.media.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["GET", "HEAD", "PUT", "POST"]
    allowed_origins = local.cors_origins
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}

resource "aws_s3_bucket_cors_configuration" "documents" {
  bucket = aws_s3_bucket.documents.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["GET", "HEAD", "PUT", "POST"]
    allowed_origins = local.cors_origins
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}
