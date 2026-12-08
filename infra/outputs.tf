# ---------------------------------------------------------------------------
# Outputs
#
# Outputs are the values you need after `terraform apply`: the URLs to open,
# the bucket names the deploy scripts use, and the role ARN GitHub Actions
# needs. They are not secrets, except the database secret ARN (an ARN, not the
# password).
# ---------------------------------------------------------------------------

output "app_url" {
  description = "Public URL of the React app."
  value       = local.dns_enabled ? "https://${local.app_fqdn}" : "https://${aws_cloudfront_distribution.web.domain_name}"
}

output "api_url" {
  description = "Public base URL of the API."
  value       = local.dns_enabled ? "https://${local.api_fqdn}" : "http://${aws_lb.this.dns_name}"
}

output "alb_dns_name" {
  description = "ALB DNS name. Useful before DNS is configured."
  value       = aws_lb.this.dns_name
}

output "cloudfront_domain_name" {
  description = "CloudFront distribution hostname."
  value       = aws_cloudfront_distribution.web.domain_name
}

output "cloudfront_distribution_id" {
  description = "CloudFront distribution ID used for cache invalidations."
  value       = aws_cloudfront_distribution.web.id
}

output "target_group_arn" {
  description = "ALB target group ARN. Useful for target-health checks in the labs."
  value       = aws_lb_target_group.api.arn
}

output "web_bucket_name" {
  description = "S3 bucket that receives the SPA build."
  value       = aws_s3_bucket.web.id
}

output "artifacts_bucket_name" {
  description = "S3 bucket that receives API release tarballs."
  value       = aws_s3_bucket.artifacts.id
}

output "media_bucket_name" {
  description = "S3 bucket for car images."
  value       = aws_s3_bucket.media.id
}

output "documents_bucket_name" {
  description = "S3 bucket for booking documents."
  value       = aws_s3_bucket.documents.id
}

output "database_secret_arn" {
  description = "Secrets Manager ARN containing the database URL."
  value       = aws_secretsmanager_secret.db.arn
}

output "database_endpoint" {
  description = "RDS hostname. Private; reachable only from the app tier."
  value       = aws_db_instance.this.address
}

output "autoscaling_group_name" {
  description = "Auto Scaling group name used by the deploy script."
  value       = aws_autoscaling_group.app.name
}

output "cloudwatch_dashboard_name" {
  description = "CloudWatch dashboard name."
  value       = aws_cloudwatch_dashboard.this.dashboard_name
}

output "alerts_topic_arn" {
  description = "SNS topic for alarms and budget notifications."
  value       = aws_sns_topic.alerts.arn
}

output "github_deploy_role_arn" {
  description = "IAM role ARN for GitHub Actions. Null when github_repo is empty."
  value       = try(aws_iam_role.github_deploy[0].arn, null)
}
