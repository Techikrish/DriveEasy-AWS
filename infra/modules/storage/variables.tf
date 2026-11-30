variable "name" {
  description = "Prefix for bucket names. Must be globally unique, so the account ID is appended."
  type        = string
}

variable "cors_origins" {
  description = "Browser origins allowed to upload directly to the media and document buckets."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
