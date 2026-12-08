# ---------------------------------------------------------------------------
# CloudFront and the SPA bucket
#
# The React app is a set of static files. It does not need a server. S3 stores
# the files, CloudFront caches them close to users, and Route 53 points the
# custom hostname at CloudFront when DNS is configured.
#
# THE BUCKET IS PRIVATE. CloudFront reads it through an Origin Access Control
# (OAC), which signs requests with SigV4. A public S3 website endpoint would
# be simpler, but it cannot do HTTPS with a custom certificate and it exposes
# the bucket directly. The private-origin pattern is the one to learn.
# ---------------------------------------------------------------------------

locals {
  web_bucket_name = "${local.name}-web-${data.aws_caller_identity.current.account_id}"

  # Served until the first `make deploy-web`. Keeping the HTML in one local
  # means the object body and its ETag cannot drift apart.
  placeholder_html = <<-HTML
    <!doctype html>
    <html lang="en">
      <head><meta charset="utf-8"><title>DriveEasy</title></head>
      <body style="font-family: system-ui; padding: 4rem; max-width: 40rem; margin: auto;">
        <h1>DriveEasy</h1>
        <p>The infrastructure is ready. Deploy the React build with <code>deploy/deploy_web.sh</code>.</p>
      </body>
    </html>
  HTML
}

# The bucket that receives `npm run build`. It contains index.html and hashed
# JS/CSS assets. Nothing is public; only this distribution may read it.
resource "aws_s3_bucket" "web" {
  bucket = local.web_bucket_name

  tags = merge(local.tags, {
    Name      = local.web_bucket_name
    Purpose   = "spa-assets"
    Component = "web"
  })
}

# Block all public access. The bucket policy below grants read access to one
# CloudFront distribution only.
resource "aws_s3_bucket_public_access_block" "web" {
  bucket = aws_s3_bucket.web.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# BucketOwnerEnforced disables ACLs. CloudFront uses a bucket policy, not an
# object ACL.
resource "aws_s3_bucket_ownership_controls" "web" {
  bucket = aws_s3_bucket.web.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Keep old index.html and asset versions so a bad deploy can be rolled back.
resource "aws_s3_bucket_versioning" "web" {
  bucket = aws_s3_bucket.web.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Encrypt the static files at rest. S3-managed keys are enough for public
# website assets; no customer data lives here.
resource "aws_s3_bucket_server_side_encryption_configuration" "web" {
  bucket = aws_s3_bucket.web.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# OAC is the modern replacement for Origin Access Identity. It supports
# SigV4, which is required for buckets in Regions that only support SigV4.
resource "aws_cloudfront_origin_access_control" "web" {
  name                              = "${local.name}-web-oac"
  description                       = "Allow this CloudFront distribution to read the private SPA bucket."
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# The distribution. The comments call out the settings that affect caching,
# security, and the single-page-app routing behaviour.
resource "aws_cloudfront_distribution" "web" {
  enabled             = true
  is_ipv6_enabled     = true
  default_root_object = "index.html"
  price_class         = "PriceClass_100"
  comment             = "${local.name} SPA"

  # A custom alias requires a validated certificate in us-east-1. Without a
  # domain, CloudFront's own hostname is used.
  aliases = local.dns_enabled ? [local.app_fqdn] : []

  origin {
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_id                = "web-s3"
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }

  default_cache_behavior {
    target_origin_id       = "web-s3"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    # AWS managed cache and security-header policies. The IDs are stable AWS
    # values; using them avoids creating and maintaining extra policies.
    # CachingOptimized: cache GET/HEAD by path and query string.
    cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6"

    # SecurityHeadersPolicy: HSTS, X-Content-Type-Options, frame options,
    # and a referrer policy. These are cheap wins for a public site.
    response_headers_policy_id = "67f7725c-6f97-4210-82d7-5512b31e9d03"
  }

  # React Router owns the URL space. If CloudFront asks S3 for /trips and S3
  # says "no such key", return index.html with 200 so the client-side router
  # can render the page. A genuinely missing hashed asset still fails in the
  # browser, which is the correct signal.
  custom_error_response {
    error_code            = 403
    response_code         = 200
    response_page_path    = "/index.html"
    error_caching_min_ttl = 10
  }

  custom_error_response {
    error_code            = 404
    response_code         = 200
    response_page_path    = "/index.html"
    error_caching_min_ttl = 10
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  # Use the free CloudFront certificate until a custom domain exists. The
  # certificate must be in us-east-1; that is why providers.tf has a second
  # provider alias.
  viewer_certificate {
    cloudfront_default_certificate = !local.dns_enabled
    acm_certificate_arn            = local.dns_enabled ? aws_acm_certificate_validation.app[0].certificate_arn : null
    ssl_support_method             = local.dns_enabled ? "sni-only" : null
    minimum_protocol_version       = local.dns_enabled ? "TLSv1.2_2021" : null
  }

  tags = merge(local.tags, { Component = "web" })
}

# Grant only this distribution permission to read only this bucket. The
# `AWS:SourceArn` condition prevents another CloudFront distribution in the
# same account from using the policy.
data "aws_iam_policy_document" "web" {
  statement {
    sid    = "AllowCloudFrontReadOnly"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.web.arn}/*"]

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.web.arn]
    }
  }

  # CloudFront always uses HTTPS to the origin, but the bucket policy states
  # the rule explicitly so a future direct S3 call cannot downgrade to HTTP.
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.web.arn,
      "${aws_s3_bucket.web.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "web" {
  bucket = aws_s3_bucket.web.id
  policy = data.aws_iam_policy_document.web.json
}

# A placeholder so the distribution has something to serve before the first
# web deploy. The real deploy overwrites index.html and adds hashed assets.
resource "aws_s3_object" "placeholder" {
  bucket       = aws_s3_bucket.web.id
  key          = "index.html"
  content_type = "text/html"

  content = local.placeholder_html

  # The ETag lets Terraform notice when the placeholder changes. Without it,
  # the object would be created once and never updated.
  etag = md5(local.placeholder_html)

  # deploy_web.sh overwrites this key with the real SPA. Ignore that
  # intentional drift so a later apply does not restore the placeholder over a
  # working deployment.
  lifecycle {
    ignore_changes = [content, etag]
  }
}
