variable "github_repo" {
  description = "GitHub repository in owner/name form. Leave empty to skip the CI role."
  type        = string
  default     = ""
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set false if the account already has one."
  type        = bool
  default     = true
}

variable "region" {
  description = "AWS Region used in the deployment policy."
  type        = string
}

variable "web_bucket_name" {
  description = "S3 bucket that receives the SPA build."
  type        = string
}

variable "web_bucket_arn" {
  description = "ARN of the SPA bucket."
  type        = string
}

variable "distribution_id" {
  description = "CloudFront distribution ID to invalidate after deploy."
  type        = string
}

variable "artifacts_bucket_name" {
  description = "S3 bucket that receives API release tarballs."
  type        = string
}

variable "artifacts_bucket_arn" {
  description = "ARN of the artifacts bucket."
  type        = string
}

variable "autoscaling_group_name" {
  description = "Auto Scaling group that receives the rolling deploy command."
  type        = string
}

variable "state_bucket_name" {
  description = "Optional Terraform state bucket the CI role may read and write."
  type        = string
  default     = ""
}

variable "lock_table_name" {
  description = "Optional Terraform lock table the CI role may use."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
