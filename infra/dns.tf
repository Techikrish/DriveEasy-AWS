# ---------------------------------------------------------------------------
# Optional DNS and HTTPS
#
# Everything in this file is skipped when `domain_name = ""`. That is why the
# rest of the stack can be deployed with AWS hostnames and no certificate.
#
# WHEN A DOMAIN IS CONFIGURED
#   1. Look up the Route 53 hosted zone (or use hosted_zone_id).
#   2. Request a certificate for app.<domain> in us-east-1 for CloudFront.
#   3. Request a certificate for api.<domain> in the workload Region for the
#      ALB.
#   4. Create the DNS records ACM needs to prove you own the domain.
#   5. Wait for validation.
#   6. Point app.<domain> at CloudFront and api.<domain> at the ALB.
#
# ACM validation is asynchronous. The `aws_acm_certificate_validation`
# resources make Terraform wait, so the ALB and CloudFront never receive an
# unvalidated certificate.
# ---------------------------------------------------------------------------

# Find the public hosted zone by name. If you already know the zone ID, set
# `hosted_zone_id` and this lookup is skipped.
data "aws_route53_zone" "this" {
  count = local.dns_enabled && var.hosted_zone_id == "" ? 1 : 0

  name         = var.domain_name
  private_zone = false
}

locals {
  zone_id = var.hosted_zone_id != "" ? var.hosted_zone_id : try(data.aws_route53_zone.this[0].zone_id, null)

  # `one()` turns a zero-or-one element list into a single object or null.
  # That keeps the validation-record loops below simple.
  app_certificate = one(aws_acm_certificate.app)
  api_certificate = one(aws_acm_certificate.api)

  # ACM tells us which DNS record to create for each certificate. The domain
  # name is the key so the records are stable across plans.
  app_validation_options = local.app_certificate == null ? {} : {
    for option in local.app_certificate.domain_validation_options : option.domain_name => option
  }
  api_validation_options = local.api_certificate == null ? {} : {
    for option in local.api_certificate.domain_validation_options : option.domain_name => option
  }
}

# CloudFront only accepts certificates from us-east-1, regardless of the
# workload Region. This is the single most common certificate mistake.
resource "aws_acm_certificate" "app" {
  count    = local.dns_enabled ? 1 : 0
  provider = aws.us_east_1

  domain_name       = local.app_fqdn
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = merge(local.tags, { Name = local.app_fqdn })
}

# The ALB certificate lives in the same Region as the ALB.
resource "aws_acm_certificate" "api" {
  count = local.dns_enabled ? 1 : 0

  domain_name       = local.api_fqdn
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = merge(local.tags, { Name = local.api_fqdn })
}

# The DNS records ACM asks you to create. They usually live at a name like
# _abc123.app.example.com and prove control of the domain.
resource "aws_route53_record" "app_validation" {
  for_each = local.app_validation_options

  zone_id         = local.zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_route53_record" "api_validation" {
  for_each = local.api_validation_options

  zone_id         = local.zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

# Block until ACM says the certificate is issued. The ALB and CloudFront refer
# to the validated certificate, so they cannot be created too early.
resource "aws_acm_certificate_validation" "app" {
  count    = local.dns_enabled ? 1 : 0
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.app[0].arn
  validation_record_fqdns = [for record in aws_route53_record.app_validation : record.fqdn]
}

resource "aws_acm_certificate_validation" "api" {
  count = local.dns_enabled ? 1 : 0

  certificate_arn         = aws_acm_certificate.api[0].arn
  validation_record_fqdns = [for record in aws_route53_record.api_validation : record.fqdn]
}

# The user-facing hostname. An alias record points at an AWS resource without
# a hard-coded IP address.
resource "aws_route53_record" "app" {
  count = local.dns_enabled ? 1 : 0

  zone_id = local.zone_id
  name    = local.app_fqdn
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.web.domain_name
    zone_id                = aws_cloudfront_distribution.web.hosted_zone_id
    evaluate_target_health = false
  }
}

# The API hostname. `evaluate_target_health = true` lets Route 53 stop
# returning an unhealthy ALB during an outage.
resource "aws_route53_record" "api" {
  count = local.dns_enabled ? 1 : 0

  zone_id = local.zone_id
  name    = local.api_fqdn
  type    = "A"

  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = true
  }
}
