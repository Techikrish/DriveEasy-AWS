output "alb_security_group_id" {
  description = "Security group attached to the ALB."
  value       = aws_security_group.alb.id
}

output "app_security_group_id" {
  description = "Security group attached to application instances."
  value       = aws_security_group.app.id
}

output "db_security_group_id" {
  description = "Security group attached to RDS."
  value       = aws_security_group.db.id
}
