data "aws_caller_identity" "current" {}

locals {
  suffix       = data.aws_caller_identity.current.account_id
  artifacts    = "${var.name}-artifacts-${local.suffix}"
  media        = "${var.name}-media-${local.suffix}"
  documents    = "${var.name}-documents-${local.suffix}"
  cors_origins = length(var.cors_origins) > 0 ? var.cors_origins : ["https://example.invalid"]
}

data "aws_iam_policy_document" "deny_insecure_transport" {
  for_each = {
    artifacts = local.artifacts
    media     = local.media
    documents = local.documents
  }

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

resource "aws_s3_bucket" "artifacts" {
  bucket = local.artifacts
  tags   = merge(var.tags, { Name = local.artifacts, Purpose = "deploy-artifacts" })
}

resource "aws_s3_bucket" "media" {
  bucket = local.media
  tags   = merge(var.tags, { Name = local.media, Purpose = "car-images" })
}

resource "aws_s3_bucket" "documents" {
  bucket = local.documents
  tags   = merge(var.tags, { Name = local.documents, Purpose = "booking-documents" })
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = {
    artifacts = aws_s3_bucket.artifacts.id
    media     = aws_s3_bucket.media.id
    documents = aws_s3_bucket.documents.id
  }

  bucket                  = each.value
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = {
    artifacts = aws_s3_bucket.artifacts.id
    media     = aws_s3_bucket.media.id
    documents = aws_s3_bucket.documents.id
  }

  bucket = each.value

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = {
    artifacts = aws_s3_bucket.artifacts.id
    media     = aws_s3_bucket.media.id
    documents = aws_s3_bucket.documents.id
  }

  bucket = each.value

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = {
    artifacts = aws_s3_bucket.artifacts.id
    media     = aws_s3_bucket.media.id
    documents = aws_s3_bucket.documents.id
  }

  bucket = each.value

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_policy" "this" {
  for_each = {
    artifacts = aws_s3_bucket.artifacts.id
    media     = aws_s3_bucket.media.id
    documents = aws_s3_bucket.documents.id
  }

  bucket = each.value
  policy = data.aws_iam_policy_document.deny_insecure_transport[each.key].json
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    id     = "clean-up-incomplete-uploads"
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
