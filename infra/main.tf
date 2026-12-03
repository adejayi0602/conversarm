# FollowUp Desk on AWS. Files in this folder, by concern:
#   network.tf   VPC, subnets, security groups        alb.tf         load balancer, HTTPS, DNS
#   database.tf  RDS PostgreSQL                        ecs.tf         container registry, ECS cluster, service, IAM
#   secrets.tf   generated secrets in Secrets Manager  email.tf       SES sending and receiving
#   github.tf    OIDC role for GitHub Actions          monitoring.tf  logs, metrics, alarms, dashboard, budget

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
  # Filled in by `terraform init -backend-config=backend.hcl` (see infra/bootstrap).
  backend "s3" {}
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  name       = "${var.project}-${var.environment}"
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  use_custom_domain = var.domain_name != "" && var.route53_zone_id != ""
  public_url        = local.use_custom_domain ? "https://${var.domain_name}" : "http://${aws_lb.main.dns_name}"

  email_enabled = var.email_domain != ""
  mail_from     = local.email_enabled ? "support@${var.email_domain}" : "support@example.com"

  # "us.anthropic.claude-haiku-5-5" → "anthropic.claude-haiku-5-5" (the model behind a cross-region inference profile)
  bedrock_base_model = replace(var.bedrock_model_id, "/^(us|eu|apac|jp|au|global)\\./", "")
}
