# ---------------------------------------------------------------------------
# Inputs
#
# Every value here can be changed without editing resource code. Defaults are
# chosen for a short, cheap learning deployment. Anything that changes the
# shape of the architecture (Region, number of AZs, NAT count, public/private
# database) is called out in the comment above it.
#
# Use terraform.tfvars for your own values; never commit that file.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Identity and naming
# ---------------------------------------------------------------------------

variable "aws_region" {
  description = "AWS Region where the VPC, EC2, RDS, ALB, and WAF live."
  type        = string
  default     = "us-east-1"

  # Changing this after an apply replaces almost everything. Pick a Region
  # close to your users before the first apply.
}

variable "project" {
  description = "Short project name used as the prefix of every resource name."
  type        = string
  default     = "driveeasy"
}

variable "environment" {
  description = "Environment name. Use `demo` for this lab; `staging` or `prod` later."
  type        = string
  default     = "demo"
}

variable "owner" {
  description = "Your name or team, written to the Owner tag. Leave empty if you prefer."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# Network
# ---------------------------------------------------------------------------

variable "vpc_cidr" {
  description = "Private IPv4 range for the VPC. /16 leaves room for three tiers in several AZs."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid IPv4 CIDR, for example 10.20.0.0/16."
  }
}

variable "availability_zone_count" {
  description = "How many Availability Zones to spread the stack across. Two is the minimum for ALB and RDS."
  type        = number
  default     = 2

  validation {
    condition     = var.availability_zone_count >= 2 && var.availability_zone_count <= 4
    error_message = "availability_zone_count must be between 2 and 4."
  }
}

variable "single_nat_gateway" {
  description = "Use one NAT Gateway instead of one per AZ. Cheaper, but an AZ failure takes down egress."
  type        = bool
  default     = true

  # A NAT Gateway is the biggest fixed cost in this lab (about $33/month).
  # Set false for a production posture: one per AZ, about $66/month for two.
}

# ---------------------------------------------------------------------------
# Application compute
# ---------------------------------------------------------------------------

variable "app_instance_type" {
  description = "EC2 size for the FastAPI instances. t3.micro is enough for a demo."
  type        = string
  default     = "t3.micro"
}

variable "app_desired_capacity" {
  description = "How many API instances to run normally."
  type        = number
  default     = 1

  # The ALB needs at least one healthy target. Set 2 if you want the instance
  # failure lab to be a no-downtime event instead of a short outage.
}

variable "app_max_size" {
  description = "Upper limit for CPU-based autoscaling."
  type        = number
  default     = 3
}

# ---------------------------------------------------------------------------
# Database
# ---------------------------------------------------------------------------

variable "db_instance_class" {
  description = "RDS instance size. db.t4g.micro is the smallest useful lab size."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_engine_version" {
  description = "PostgreSQL major version. The app needs 14 or newer for the GiST exclusion constraint."
  type        = string
  default     = "16"
}

variable "db_multi_az" {
  description = "Run a synchronous standby in a second AZ. Required for the failover lab."
  type        = bool
  default     = false

  # false halves the cost. true is the production answer: RDS fails over
  # automatically when the primary AZ disappears.
}

variable "db_deletion_protection" {
  description = "Stop Terraform from deleting the database by accident. Keep false for a lab."
  type        = bool
  default     = false
}

variable "db_skip_final_snapshot" {
  description = "Skip the final RDS snapshot when the database is deleted. Keep true for a lab."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# Release and edge protection
# ---------------------------------------------------------------------------

variable "artifact_version" {
  description = "Folder under s3://<artifacts>/releases/ that instances download at boot."
  type        = string
  default     = "latest"

  # Use a git SHA in a real deployment so a rollback means changing this value
  # back, not overwriting the `latest` pointer.
}

variable "waf_rate_limit" {
  description = "Requests allowed from one IP in any five-minute window before WAF blocks it."
  type        = number
  default     = 2000
}

# ---------------------------------------------------------------------------
# Cost guardrails
# ---------------------------------------------------------------------------

variable "monthly_budget_usd" {
  description = "Monthly AWS Budget limit in US dollars."
  type        = number
  default     = 100

  # This creates an account-wide budget with alerts at 80% actual spend and
  # 100% forecasted spend. It notifies; it does not stop resources.
}

variable "alert_email" {
  description = "Email for CloudWatch alarm and budget notifications. Leave empty to skip the subscription."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# Optional custom domain and HTTPS
# ---------------------------------------------------------------------------

variable "domain_name" {
  description = "Apex domain for the app, for example example.com. Leave empty to use AWS hostnames."
  type        = string
  default     = ""

  # When set, Terraform creates app.<domain> and api.<domain>, requests ACM
  # certificates, validates them with Route 53, and enables HTTPS.
}

variable "hosted_zone_id" {
  description = "Existing Route 53 hosted zone ID. Leave empty to look it up from domain_name."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# Optional GitHub Actions deployment role
# ---------------------------------------------------------------------------

variable "github_repo" {
  description = "GitHub repository in owner/name form for OIDC deploys. Leave empty to skip the role."
  type        = string
  default     = ""

  # This is not a secret. It is part of the trust policy: only workflows from
  # this repository on the main branch may assume the deploy role.
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set false if your account already has one."
  type        = bool
  default     = true
}

variable "terraform_state_bucket" {
  description = "Optional state bucket name the GitHub Terraform role may use. Leave empty to skip."
  type        = string
  default     = ""
}

variable "terraform_lock_table" {
  description = "Optional DynamoDB lock table the GitHub Terraform role may use. Leave empty to skip."
  type        = string
  default     = ""
}
