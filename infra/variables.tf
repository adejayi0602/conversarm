variable "region" {
  description = "AWS region. Must support Bedrock (with your chosen model) and, for inbound email, SES receiving (e.g. us-east-1, us-west-2, eu-west-1)."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  type    = string
  default = "followup-desk"
}

variable "environment" {
  type    = string
  default = "production"
}

variable "github_repo" {
  description = "GitHub repository allowed to deploy, as owner/name (e.g. adejayi0602/followup-desk)."
  type        = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repo))
    error_message = "Use the form owner/name."
  }
}

variable "create_github_oidc_provider" {
  description = "An AWS account can have only one GitHub OIDC provider. Set false if yours already has one."
  type        = bool
  default     = true
}

variable "admin_email" {
  description = "Email for the first dashboard agent. Its password is generated and stored in Secrets Manager."
  type        = string
}

variable "alarm_email" {
  description = "Where CloudWatch alarms and budget warnings are emailed. You must click the confirmation link AWS sends."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Email a warning when the forecast monthly AWS cost for this account goes above this."
  type        = number
  default     = 80
}

# ----- Domain (optional). Without it, the app runs on the load balancer's http:// address. -----

variable "domain_name" {
  description = "Hostname for the app, e.g. support.example.com. Needs route53_zone_id too. Leave empty to use the ALB address over HTTP."
  type        = string
  default     = ""
}

variable "route53_zone_id" {
  description = "Route 53 hosted zone that contains domain_name (and email_domain, if set)."
  type        = string
  default     = ""
}

# ----- Email (optional) -----

variable "email_domain" {
  description = "Domain for support email, e.g. help.example.com. The app sends from support@<this> and receives at <anything>@<this>. Use a subdomain so your normal email isn't affected. Leave empty to run without email."
  type        = string
  default     = ""
}

variable "enable_inbound_email" {
  description = "Receive email through SES. Turn on AFTER the first successful deploy (the app must be running to confirm the SNS subscription)."
  type        = bool
  default     = false
}

# ----- AI -----

variable "bedrock_model_id" {
  description = "Bedrock model or inference profile ID. The prefix must match the region (us. for US regions, eu. for EU)."
  type        = string
  default     = "us.anthropic.claude-haiku-5-5"
}

# ----- Sizes -----

variable "task_cpu" {
  type    = number
  default = 256
}

variable "task_memory" {
  type    = number
  default = 512
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_deletion_protection" {
  description = "Set true once real customers depend on it. While learning, false lets `terraform destroy` clean up."
  type        = bool
  default     = false
}

variable "container_insights" {
  description = "ECS Container Insights: richer metrics, extra cost."
  type        = bool
  default     = false
}
