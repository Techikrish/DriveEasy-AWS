output "alb_arn" {
  description = "ALB ARN."
  value       = aws_lb.this.arn
}

output "alb_arn_suffix" {
  description = "ALB ARN suffix used by CloudWatch dimensions."
  value       = aws_lb.this.arn_suffix
}

output "alb_dns_name" {
  description = "Public DNS name of the ALB."
  value       = aws_lb.this.dns_name
}

output "alb_zone_id" {
  description = "Route 53 hosted zone ID of the ALB."
  value       = aws_lb.this.zone_id
}

output "target_group_arn" {
  description = "Target group ARN."
  value       = aws_lb_target_group.api.arn
}

output "target_group_arn_suffix" {
  description = "Target group ARN suffix used by CloudWatch dimensions."
  value       = aws_lb_target_group.api.arn_suffix
}

output "autoscaling_group_name" {
  description = "Auto Scaling group name."
  value       = aws_autoscaling_group.app.name
}

output "instance_role_arn" {
  description = "IAM role assumed by API instances."
  value       = aws_iam_role.app.arn
}

output "log_group_name" {
  description = "CloudWatch Logs group for API output."
  value       = aws_cloudwatch_log_group.api.name
}

output "app_secret_arn" {
  description = "Secrets Manager ARN holding the JWT signing key."
  value       = aws_secretsmanager_secret.app.arn
}
