# ---------------------------------------------------------------------------
# Terraform and provider versions
#
# WHY THIS FILE EXISTS
# Terraform downloads two kinds of code: Terraform itself and the AWS provider.
# Pinning both makes a plan reproducible on your laptop, in CI, and six months
# from now. Without a pin, a newer provider can change a default and turn a
# harmless plan into a replacement.
#
# WHAT TO DO IF TERRAFORM COMPLAINS
# Run `terraform init` after changing this file. If the installed Terraform is
# older than 1.9, upgrade it; several plan and validation features used by this
# project need a modern version.
# ---------------------------------------------------------------------------

terraform {
  required_version = ">= 1.9.0"

  required_providers {
    # The AWS provider is the plugin that turns .tf files into AWS API calls.
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }

    # The random provider generates the database password and JWT signing key.
    # It does not talk to AWS and costs nothing.
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
