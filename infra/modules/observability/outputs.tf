output "sns_topic_arn" {
  description = "SNS topic that receives alarm notifications."
  value       = aws_sns_topic.alerts.arn
}

output "dashboard_name" {
  description = "CloudWatch dashboard name, if created."
  value       = try(aws_cloudwatch_dashboard.this[0].dashboard_name, null)
}
