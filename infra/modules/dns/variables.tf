terraform {
  required_providers {
    aws = {
      source                = "hashicorp/aws"
      configuration_aliases = [aws.us_east_1]
    }
  }
}

variable "domain_name" {
  description = "Apex domain, for example driveeasy.example. Leave empty to skip DNS and certificates."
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

variable "tags" {
  description = "Tags applied to certificates."
  type        = map(string)
  default     = {}
}
