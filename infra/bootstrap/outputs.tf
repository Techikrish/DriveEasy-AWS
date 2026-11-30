output "state_bucket_name" {
  description = "S3 bucket for Terraform state."
  value       = aws_s3_bucket.state.id
}

output "state_bucket_arn" {
  description = "ARN of the Terraform state bucket."
  value       = aws_s3_bucket.state.arn
}

output "lock_table_name" {
  description = "DynamoDB lock table."
  value       = aws_dynamodb_table.locks.name
}

output "backend_config" {
  description = "Values to put in infra/envs/demo/backend.tf."
  value = {
    bucket         = aws_s3_bucket.state.id
    key            = "driveeasy/demo/terraform.tfstate"
    region         = var.aws_region
    dynamodb_table = aws_dynamodb_table.locks.name
  }
}
