variable "name" {
  description = "Prefix for the web bucket and distribution."
  type        = string
}

variable "aliases" {
  description = "Custom domain names for the distribution. Requires a validated ACM certificate in us-east-1."
  type        = list(string)
  default     = []
}

variable "certificate_arn" {
  description = "ACM certificate ARN in us-east-1. Leave empty to use the CloudFront default certificate."
  type        = string
  default     = ""
}

variable "price_class" {
  description = "CloudFront price class. PriceClass_100 is the cheapest and covers North America and Europe."
  type        = string
  default     = "PriceClass_100"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
