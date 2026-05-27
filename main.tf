provider "aws" {
  region = var.aws_region
}

module "networking" {
  source = "./modules/networking"
  vpc_cidr = var.vpc_cidr
  environment = var.environment
  project_name = var.project_name
  availability_zones_count = var.availability_zones_count
  tags= var.tags
  common_tags = var.common_tags
}

module "security" {
  source = "./modules/security"
  project_name = var.project_name
  environment = var.environment
  vpc_id = module.networking.vpc_id
  common_tags = var.common_tags
  enable_ssh_access = var.enable_ssh_access
  ssh_cidr_blocks = var.ssh_cidr_blocks
}

module "compute" {
  source = "./modules/compute"
  project_name = var.project_name
  environment = var.environment
  instance_type = var.instance_type
  key_pair_name = var.key_pair_name
  ec2_security_group_id = module.security.ec2_security_group_id
  alb_security_group_id = module.security.alb_security_group_id
  app_version = var.app_version
  common_tags = var.common_tags
  vpc_id = module.networking.vpc_id
  public_subnet_ids = module.networking.public_subnets_ids
  min_size = var.min_size
  max_size = var.max_size
  desired_capacity = var.desired_capacity
  alert_email = var.alert_email
  log_retention_days = var.log_retention_days
}

resource "aws_budgets_budget" "free_tier_guard" {
  name         = "${var.project_name}-${var.environment}-free-tier-guard"
  budget_type  = "COST"
  limit_amount = var.monthly_budget_limit
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}