output "role_arn" {
  description = "IAM role ARN for GitHub Actions. Empty when github_repo is not set."
  value       = try(aws_iam_role.deploy[0].arn, null)
}
