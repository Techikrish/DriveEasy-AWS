output "enabled" {
  description = "Whether DNS and certificates were configured."
  value       = local.enabled
}

output "zone_id" {
  description = "Route 53 hosted zone ID."
  value       = local.zone_id
}

output "app_fqdn" {
  description = "Fully qualified domain for the React app."
  value       = local.enabled ? local.app_fqdn : null
}

output "api_fqdn" {
  description = "Fully qualified domain for the API."
  value       = local.enabled ? local.api_fqdn : null
}

output "app_certificate_arn" {
  description = "Validated us-east-1 certificate for CloudFront."
  value       = try(aws_acm_certificate_validation.app[0].certificate_arn, null)
}

output "api_certificate_arn" {
  description = "Validated certificate for the ALB."
  value       = try(aws_acm_certificate_validation.api[0].certificate_arn, null)
}
