output "instance_id" {
  description = "RDS instance identifier."
  value       = aws_db_instance.this.identifier
}

output "address" {
  description = "RDS hostname. Never expose this publicly."
  value       = aws_db_instance.this.address
}

output "port" {
  description = "RDS port."
  value       = aws_db_instance.this.port
}

output "database_name" {
  description = "Initial database name."
  value       = aws_db_instance.this.db_name
}

output "secret_arn" {
  description = "Secrets Manager secret holding the database URL."
  value       = aws_secretsmanager_secret.db.arn
}

output "security_group_id" {
  description = "RDS security group."
  value       = var.security_group_id
}
