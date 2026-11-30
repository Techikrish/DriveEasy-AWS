variable "name" {
  description = "Prefix for the ALB, Auto Scaling group, and IAM resources."
  type        = string
}

variable "environment" {
  description = "Deployment environment name, passed to the application."
  type        = string
  default     = "production"
}

variable "vpc_id" {
  description = "VPC ID."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnets for the ALB."
  type        = list(string)
}

variable "app_subnet_ids" {
  description = "Private subnets for EC2 instances."
  type        = list(string)
}

variable "alb_security_group_id" {
  description = "Security group for the ALB."
  type        = string
}

variable "app_security_group_id" {
  description = "Security group for EC2 instances."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t3.micro"
}

variable "ami_id" {
  description = "Optional AMI override. Leave empty to use the latest Amazon Linux 2023 AMI."
  type        = string
  default     = ""
}

variable "min_size" {
  description = "Minimum Auto Scaling group size."
  type        = number
  default     = 1
}

variable "desired_capacity" {
  description = "Desired Auto Scaling group size."
  type        = number
  default     = 1
}

variable "max_size" {
  description = "Maximum Auto Scaling group size."
  type        = number
  default     = 3
}

variable "app_port" {
  description = "Port the FastAPI process listens on."
  type        = number
  default     = 8000
}

variable "certificate_arn" {
  description = "Optional ACM certificate ARN for the ALB HTTPS listener."
  type        = string
  default     = ""
}

variable "db_secret_arn" {
  description = "Secrets Manager ARN containing the database URL."
  type        = string
}

variable "media_bucket_name" {
  description = "Bucket for car images."
  type        = string
}

variable "media_bucket_arn" {
  description = "ARN of the media bucket."
  type        = string
}

variable "documents_bucket_name" {
  description = "Bucket for booking documents."
  type        = string
}

variable "documents_bucket_arn" {
  description = "ARN of the documents bucket."
  type        = string
}

variable "artifacts_bucket_name" {
  description = "Bucket that holds the API release tarball."
  type        = string
}

variable "artifacts_bucket_arn" {
  description = "ARN of the artifacts bucket."
  type        = string
}

variable "artifact_version" {
  description = "Release prefix under s3://<artifacts>/releases/. Use a git SHA in CI."
  type        = string
  default     = "latest"
}

variable "cors_origins" {
  description = "Browser origins allowed to call the API."
  type        = list(string)
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention for application logs."
  type        = number
  default     = 14
}

variable "health_check_path" {
  description = "ALB target group health check path."
  type        = string
  default     = "/health"
}

variable "wait_for_capacity_timeout" {
  description = "How long Terraform waits for healthy instances. Set to 0 in a control-plane-only test."
  type        = string
  default     = "10m"
}

variable "force_delete" {
  description = "Allow Terraform to delete the Auto Scaling group even if it still has instances."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
