variable "aws_region" {
  description = "Workload Region."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name used in resource names."
  type        = string
  default     = "driveeasy"
}

variable "environment" {
  description = "Environment name."
  type        = string
  default     = "demo"
}

variable "owner" {
  description = "Owner tag, for example your name or team."
  type        = string
  default     = ""
}

variable "vpc_cidr" {
  description = "VPC CIDR block."
  type        = string
  default     = "10.20.0.0/16"
}

variable "availability_zone_count" {
  description = "Number of Availability Zones. Two is the minimum for an ALB and RDS."
  type        = number
  default     = 2
}

variable "single_nat_gateway" {
  description = "Use one NAT Gateway to keep the demo cheap."
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "Enable VPC flow logs. Useful in production, optional in a demo."
  type        = bool
  default     = false
}

variable "app_instance_type" {
  description = "EC2 instance type for the API."
  type        = string
  default     = "t3.micro"
}

variable "app_ami_id" {
  description = "Optional AMI override. Leave empty to use the latest Amazon Linux 2023 AMI."
  type        = string
  default     = ""
}

variable "app_min_size" {
  description = "Minimum API instance count."
  type        = number
  default     = 1
}

variable "app_desired_capacity" {
  description = "Desired API instance count."
  type        = number
  default     = 1
}

variable "app_max_size" {
  description = "Maximum API instance count."
  type        = number
  default     = 3
}

variable "wait_for_capacity_timeout" {
  description = "How long Terraform waits for healthy instances. Use 0 for a control-plane-only test."
  type        = string
  default     = "10m"
}

variable "db_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_engine_version" {
  description = "PostgreSQL major version."
  type        = string
  default     = "16"
}

variable "db_name" {
  description = "Initial database name."
  type        = string
  default     = "driveeasy"
}

variable "db_username" {
  description = "RDS master username."
  type        = string
  default     = "driveeasy"
}

variable "db_multi_az" {
  description = "Run RDS with a standby. Recommended for production."
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "Automated backup retention."
  type        = number
  default     = 7
}

variable "db_deletion_protection" {
  description = "Block accidental RDS deletion. Keep false for a lab you plan to tear down."
  type        = bool
  default     = false
}

variable "db_skip_final_snapshot" {
  description = "Skip the final RDS snapshot on delete."
  type        = bool
  default     = true
}

variable "artifact_version" {
  description = "Release prefix under s3://<artifacts>/releases/."
  type        = string
  default     = "latest"
}

variable "app_log_retention_days" {
  description = "CloudWatch Logs retention for API logs."
  type        = number
  default     = 14
}

variable "waf_rate_limit" {
  description = "Per-IP request limit in a five-minute window."
  type        = number
  default     = 2000
}

variable "monthly_budget_usd" {
  description = "Monthly AWS budget in USD."
  type        = number
  default     = 100
}

variable "alert_email" {
  description = "Email for CloudWatch alarms and budget alerts. Leave empty to skip."
  type        = string
  default     = ""
}

variable "enable_dashboard" {
  description = "Create the CloudWatch dashboard."
  type        = bool
  default     = true
}

variable "enable_budget" {
  description = "Create the monthly AWS Budget. Disable when budgets are managed centrally."
  type        = bool
  default     = true
}

variable "domain_name" {
  description = "Apex domain, for example driveeasy.example. Leave empty to use CloudFront and ALB DNS names."
  type        = string
  default     = ""
}

variable "hosted_zone_id" {
  description = "Existing Route 53 hosted zone ID. Leave empty to look it up by domain name."
  type        = string
  default     = ""
}

variable "app_subdomain" {
  description = "Subdomain for the React app."
  type        = string
  default     = "app"
}

variable "api_subdomain" {
  description = "Subdomain for the API."
  type        = string
  default     = "api"
}

variable "github_repo" {
  description = "GitHub repository in owner/name form, used for OIDC deploys. Leave empty to skip."
  type        = string
  default     = ""
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set false if the account already has one."
  type        = bool
  default     = true
}

variable "terraform_state_bucket" {
  description = "Optional state bucket name for the CI role."
  type        = string
  default     = ""
}

variable "terraform_lock_table" {
  description = "Optional DynamoDB lock table for the CI role."
  type        = string
  default     = ""
}
