# ---------------------------------------------------------------------------
# Shared values
#
# Locals are named expressions. They are not resources and create nothing in
# AWS. They exist so a value is written once and reused everywhere.
#
# Read this file first when you are tracing a name. For example, every resource
# called `driveeasy-demo-*` gets the `driveeasy-demo` prefix from `local.name`.
# Change `environment` in terraform.tfvars and the prefix changes everywhere.
# ---------------------------------------------------------------------------

locals {
  # Short prefix used in resource names and Name tags. AWS requires many names
  # to be unique inside an account and Region, so a project/environment prefix
  # avoids collisions with anything else you run.
  name = "${var.project}-${var.environment}"

  # Tags applied through the provider's default_tags block. These are for
  # humans and cost reports, not for security. `Owner` is deliberately a
  # variable: put your name or team there so a forgotten stack has an owner.
  tags = {
    Project     = "DriveEasy"
    Environment = var.environment
    ManagedBy   = "Terraform"
    Owner       = var.owner
    Repository  = var.github_repo
  }

  # The optional custom hostnames. When domain_name is empty these are empty
  # strings and Terraform skips DNS, ACM, and HTTPS on the ALB.
  dns_enabled = var.domain_name != ""
  app_fqdn    = local.dns_enabled ? "app.${var.domain_name}" : ""
  api_fqdn    = local.dns_enabled ? "api.${var.domain_name}" : ""

  # Browser origins allowed to call the API and upload files directly to S3.
  # CloudFront's own hostname always works; the custom app hostname is added
  # only when DNS is configured. Keeping one list means the API CORS setting,
  # the S3 CORS rules, and the SPA origin cannot drift apart.
  cors_origins = concat(
    ["https://${aws_cloudfront_distribution.web.domain_name}"],
    local.dns_enabled ? ["https://${local.app_fqdn}"] : [],
  )

  # Fixed application ports. They are locals rather than variables because
  # changing them requires matching changes in the app, the ALB, and the
  # security groups. A beginner should not have to change four places.
  app_port = 8000
  db_port  = 5432

  # The database name and master username are not secrets. The password is
  # generated in database.tf and stored in Secrets Manager.
  db_name     = "driveeasy"
  db_username = "driveeasy"
}
