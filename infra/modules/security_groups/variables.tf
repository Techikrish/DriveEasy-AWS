variable "name" {
  description = "Prefix used for security group names."
  type        = string
}

variable "vpc_id" {
  description = "VPC where the security groups live."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR, used to allow DNS to the VPC resolver."
  type        = string
}

variable "app_port" {
  description = "Port the FastAPI process listens on."
  type        = number
  default     = 8000
}

variable "db_port" {
  description = "PostgreSQL port."
  type        = number
  default     = 5432
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
