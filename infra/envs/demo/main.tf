locals {
  name = "${var.project}-${var.environment}"

  tags = {
    Project     = "DriveEasy"
    Environment = var.environment
    ManagedBy   = "Terraform"
    Owner       = var.owner
    Repository  = var.github_repo
  }

  app_aliases  = var.domain_name == "" ? [] : ["${var.app_subdomain}.${var.domain_name}"]
  cors_origins = concat(["https://${module.edge.distribution_domain_name}"], local.app_aliases)
}

module "network" {
  source = "../../modules/network"

  name                    = local.name
  region                  = var.aws_region
  cidr_block              = var.vpc_cidr
  availability_zone_count = var.availability_zone_count
  single_nat_gateway      = var.single_nat_gateway
  enable_flow_logs        = var.enable_flow_logs
  tags                    = local.tags
}

module "security_groups" {
  source = "../../modules/security_groups"

  name     = local.name
  vpc_id   = module.network.vpc_id
  vpc_cidr = var.vpc_cidr
  tags     = local.tags
}

module "dns" {
  source = "../../modules/dns"

  domain_name    = var.domain_name
  hosted_zone_id = var.hosted_zone_id
  app_subdomain  = var.app_subdomain
  api_subdomain  = var.api_subdomain
  tags           = local.tags

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
}

module "edge" {
  source = "../../modules/edge"

  name            = local.name
  aliases         = local.app_aliases
  certificate_arn = module.dns.app_certificate_arn == null ? "" : module.dns.app_certificate_arn
  tags            = local.tags
}

module "storage" {
  source = "../../modules/storage"

  name         = local.name
  cors_origins = local.cors_origins
  tags         = local.tags
}

module "data" {
  source = "../../modules/data"

  name                  = local.name
  subnet_ids            = module.network.data_subnet_ids
  security_group_id     = module.security_groups.db_security_group_id
  instance_class        = var.db_instance_class
  engine_version        = var.db_engine_version
  db_name               = var.db_name
  username              = var.db_username
  multi_az              = var.db_multi_az
  backup_retention_days = var.db_backup_retention_days
  deletion_protection   = var.db_deletion_protection
  skip_final_snapshot   = var.db_skip_final_snapshot
  tags                  = local.tags
}

module "app" {
  source = "../../modules/app"

  name                      = local.name
  environment               = var.environment
  vpc_id                    = module.network.vpc_id
  public_subnet_ids         = module.network.public_subnet_ids
  app_subnet_ids            = module.network.app_subnet_ids
  alb_security_group_id     = module.security_groups.alb_security_group_id
  app_security_group_id     = module.security_groups.app_security_group_id
  instance_type             = var.app_instance_type
  ami_id                    = var.app_ami_id
  min_size                  = var.app_min_size
  desired_capacity          = var.app_desired_capacity
  max_size                  = var.app_max_size
  certificate_arn           = module.dns.api_certificate_arn == null ? "" : module.dns.api_certificate_arn
  db_secret_arn             = module.data.secret_arn
  media_bucket_name         = module.storage.media_bucket_name
  media_bucket_arn          = module.storage.media_bucket_arn
  documents_bucket_name     = module.storage.documents_bucket_name
  documents_bucket_arn      = module.storage.documents_bucket_arn
  artifacts_bucket_name     = module.storage.artifacts_bucket_name
  artifacts_bucket_arn      = module.storage.artifacts_bucket_arn
  artifact_version          = var.artifact_version
  cors_origins              = local.cors_origins
  log_retention_days        = var.app_log_retention_days
  wait_for_capacity_timeout = var.wait_for_capacity_timeout
  tags                      = local.tags
}

module "waf" {
  source = "../../modules/waf"

  name       = local.name
  alb_arn    = module.app.alb_arn
  rate_limit = var.waf_rate_limit
  tags       = local.tags
}

module "observability" {
  source = "../../modules/observability"

  name                    = local.name
  region                  = var.aws_region
  alb_arn_suffix          = module.app.alb_arn_suffix
  target_group_arn_suffix = module.app.target_group_arn_suffix
  autoscaling_group_name  = module.app.autoscaling_group_name
  db_instance_id          = module.data.instance_id
  alert_email             = var.alert_email
  monthly_budget_usd      = var.monthly_budget_usd
  enable_dashboard        = var.enable_dashboard
  enable_budget           = var.enable_budget
  tags                    = local.tags
}

module "ci" {
  source = "../../modules/ci"

  github_repo            = var.github_repo
  create_oidc_provider   = var.create_oidc_provider
  region                 = var.aws_region
  web_bucket_name        = module.edge.bucket_name
  web_bucket_arn         = module.edge.bucket_arn
  distribution_id        = module.edge.distribution_id
  artifacts_bucket_name  = module.storage.artifacts_bucket_name
  artifacts_bucket_arn   = module.storage.artifacts_bucket_arn
  autoscaling_group_name = module.app.autoscaling_group_name
  state_bucket_name      = var.terraform_state_bucket
  lock_table_name        = var.terraform_lock_table
  tags                   = local.tags
}

resource "aws_route53_record" "app" {
  count = var.domain_name == "" ? 0 : 1

  zone_id = module.dns.zone_id
  name    = module.dns.app_fqdn
  type    = "A"

  alias {
    name                   = module.edge.distribution_domain_name
    zone_id                = module.edge.distribution_hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "api" {
  count = var.domain_name == "" ? 0 : 1

  zone_id = module.dns.zone_id
  name    = module.dns.api_fqdn
  type    = "A"

  alias {
    name                   = module.app.alb_dns_name
    zone_id                = module.app.alb_zone_id
    evaluate_target_health = true
  }
}
