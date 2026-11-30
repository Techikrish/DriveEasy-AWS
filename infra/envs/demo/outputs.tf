output "app_url" {
  description = "Public URL of the React app."
  value       = var.domain_name == "" ? "https://${module.edge.distribution_domain_name}" : "https://${module.dns.app_fqdn}"
}

output "api_url" {
  description = "Public base URL of the API."
  value       = var.domain_name == "" ? "http://${module.app.alb_dns_name}" : "https://${module.dns.api_fqdn}"
}

output "alb_dns_name" {
  description = "ALB DNS name. Use this before DNS is configured."
  value       = module.app.alb_dns_name
}

output "cloudfront_domain_name" {
  description = "CloudFront distribution hostname."
  value       = module.edge.distribution_domain_name
}

output "web_bucket_name" {
  description = "S3 bucket that receives the SPA build."
  value       = module.edge.bucket_name
}

output "artifacts_bucket_name" {
  description = "S3 bucket that receives API release tarballs."
  value       = module.storage.artifacts_bucket_name
}

output "media_bucket_name" {
  description = "S3 bucket for car images."
  value       = module.storage.media_bucket_name
}

output "documents_bucket_name" {
  description = "S3 bucket for booking documents."
  value       = module.storage.documents_bucket_name
}

output "database_secret_arn" {
  description = "Secrets Manager ARN containing the database URL."
  value       = module.data.secret_arn
}

output "database_endpoint" {
  description = "RDS hostname. Private; reachable only from the app tier."
  value       = module.data.address
}

output "autoscaling_group_name" {
  description = "Auto Scaling group name."
  value       = module.app.autoscaling_group_name
}

output "cloudwatch_dashboard_name" {
  description = "CloudWatch dashboard name."
  value       = module.observability.dashboard_name
}

output "alerts_topic_arn" {
  description = "SNS topic for alarms and budget notifications."
  value       = module.observability.sns_topic_arn
}

output "github_deploy_role_arn" {
  description = "IAM role ARN for GitHub Actions, when github_repo is set."
  value       = module.ci.role_arn
}
