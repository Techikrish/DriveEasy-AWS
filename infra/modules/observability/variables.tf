variable "name" {
  description = "Prefix for alarms, dashboard, and budget."
  type        = string
}

variable "region" {
  description = "AWS Region for the dashboard widgets."
  type        = string
}

variable "alb_arn_suffix" {
  description = "ALB ARN suffix from the app module."
  type        = string
}

variable "target_group_arn_suffix" {
  description = "Target group ARN suffix from the app module."
  type        = string
}

variable "autoscaling_group_name" {
  description = "Auto Scaling group name."
  type        = string
}

variable "db_instance_id" {
  description = "RDS instance identifier."
  type        = string
}

variable "alert_email" {
  description = "Email subscribed to alarms and budget notifications. Leave empty to skip the subscription."
  type        = string
  default     = ""
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget. Alerts fire at 80% actual and 100% forecasted."
  type        = number
  default     = 100
}

variable "enable_dashboard" {
  description = "Create a CloudWatch dashboard. Disable for a control-plane-only test."
  type        = bool
  default     = true
}

variable "enable_budget" {
  description = "Create the monthly AWS Budget. Disable when budgets are managed centrally."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
