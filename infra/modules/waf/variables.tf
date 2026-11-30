variable "name" {
  description = "Prefix for the web ACL."
  type        = string
}

variable "alb_arn" {
  description = "ARN of the public ALB to protect."
  type        = string
}

variable "rate_limit" {
  description = "Maximum requests from one IP in any five-minute window before blocking."
  type        = number
  default     = 2000
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
