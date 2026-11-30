variable "name" {
  description = "Prefix for the RDS instance and secret."
  type        = string
}

variable "subnet_ids" {
  description = "Private data subnet IDs for the DB subnet group."
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group that allows PostgreSQL from the application tier."
  type        = string
}

variable "instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t4g.micro"
}

variable "engine_version" {
  description = "PostgreSQL major version. AWS resolves the latest minor release."
  type        = string
  default     = "16"
}

variable "db_name" {
  description = "Initial database name."
  type        = string
  default     = "driveeasy"
}

variable "username" {
  description = "Master username."
  type        = string
  default     = "driveeasy"
}

variable "multi_az" {
  description = "Run a standby in a second AZ. Recommended for production, not for a demo."
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Automated backup retention. Zero disables backups."
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_days >= 0 && var.backup_retention_days <= 35
    error_message = "backup_retention_days must be between 0 and 35."
  }
}

variable "deletion_protection" {
  description = "Block accidental deletion of the database."
  type        = bool
  default     = false
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on delete. Keep true for labs, false for production."
  type        = bool
  default     = true
}

variable "secret_recovery_window_days" {
  description = "Days a deleted secret can be recovered. Zero deletes immediately, which is convenient for labs."
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
