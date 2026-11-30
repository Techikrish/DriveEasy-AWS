data "aws_route53_zone" "this" {
  count = var.domain_name != "" && var.hosted_zone_id == "" ? 1 : 0

  name         = var.domain_name
  private_zone = false
}

locals {
  enabled  = var.domain_name != ""
  zone_id  = var.hosted_zone_id != "" ? var.hosted_zone_id : try(data.aws_route53_zone.this[0].zone_id, null)
  app_fqdn = "${var.app_subdomain}.${var.domain_name}"
  api_fqdn = "${var.api_subdomain}.${var.domain_name}"

  app_cert = one(aws_acm_certificate.app)
  api_cert = one(aws_acm_certificate.api)

  app_dvos = local.app_cert == null ? {} : {
    for dvo in local.app_cert.domain_validation_options : dvo.domain_name => dvo
  }
  api_dvos = local.api_cert == null ? {} : {
    for dvo in local.api_cert.domain_validation_options : dvo.domain_name => dvo
  }
}

# CloudFront only accepts certificates from us-east-1.
resource "aws_acm_certificate" "app" {
  count    = local.enabled ? 1 : 0
  provider = aws.us_east_1

  domain_name       = local.app_fqdn
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = merge(var.tags, { Name = local.app_fqdn })
}

# The ALB certificate lives in the workload Region.
resource "aws_acm_certificate" "api" {
  count = local.enabled ? 1 : 0

  domain_name       = local.api_fqdn
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = merge(var.tags, { Name = local.api_fqdn })
}

resource "aws_route53_record" "app_validation" {
  for_each = local.app_dvos

  zone_id         = local.zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_route53_record" "api_validation" {
  for_each = local.api_dvos

  zone_id         = local.zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "app" {
  count    = local.enabled ? 1 : 0
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.app[0].arn
  validation_record_fqdns = [for record in aws_route53_record.app_validation : record.fqdn]
}

resource "aws_acm_certificate_validation" "api" {
  count = local.enabled ? 1 : 0

  certificate_arn         = aws_acm_certificate.api[0].arn
  validation_record_fqdns = [for record in aws_route53_record.api_validation : record.fqdn]
}
