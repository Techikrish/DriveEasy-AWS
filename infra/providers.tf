# ---------------------------------------------------------------------------
# AWS providers
#
# A provider is the connection between Terraform and an API. This project needs
# two AWS provider configurations:
#
#   1. The default provider, used for almost everything. It lives in the Region
#      you choose in `aws_region`.
#
#   2. A second provider fixed to us-east-1. CloudFront only accepts TLS
#      certificates from us-east-1, even when the rest of the stack runs
#      somewhere else. This is an AWS rule, not a Terraform preference.
#
# `default_tags` adds the same labels to every resource automatically. That is
# how cost reports, ownership, and cleanup scripts know what belongs together.
# Individual resources can still add a Name tag on top.
# ---------------------------------------------------------------------------

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.tags
  }
}

provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = local.tags
  }
}
