output "app_url" {
  description = "Customer page: <app_url>/support — Agent dashboard: <app_url>/login"
  value       = local.public_url
}

output "admin_email" {
  value = var.admin_email
}

output "admin_password_command" {
  description = "Run this to read the first agent's password (it's only in Secrets Manager)."
  value       = "aws secretsmanager get-secret-value --secret-id ${aws_secretsmanager_secret.app.name} --query SecretString --output text | jq -r .ADMIN_PASSWORD"
}

output "github_variables" {
  description = "Set these as GitHub Actions variables (Settings → Secrets and variables → Actions → Variables)."
  value = {
    AWS_REGION        = local.region
    AWS_ROLE_ARN      = aws_iam_role.github_deploy.arn
    ECR_REPOSITORY    = aws_ecr_repository.app.name
    ECS_CLUSTER       = aws_ecs_cluster.main.name
    ECS_SERVICE       = aws_ecs_service.app.name
    ECS_TASK_FAMILY   = aws_ecs_task_definition.app.family
    ECS_DESIRED_COUNT = "1"
    APP_URL           = local.public_url
  }
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "dashboard_url" {
  value = "https://${local.region}.console.aws.amazon.com/cloudwatch/home?region=${local.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "logs_command" {
  value = "aws logs tail ${aws_cloudwatch_log_group.app.name} --follow --format short"
}

output "email_dns_records" {
  description = "If your DNS is NOT in Route 53, create these records yourself at your DNS provider."
  value = local.email_enabled && var.route53_zone_id == "" ? concat(
    [for t in local.dkim_tokens : "CNAME ${t}._domainkey.${var.email_domain} → ${t}.dkim.amazonses.com"],
    ["TXT   ${var.email_domain} → \"v=spf1 include:amazonses.com ~all\""],
    var.enable_inbound_email ? ["MX    ${var.email_domain} → 10 inbound-smtp.${local.region}.amazonaws.com"] : [],
  ) : []
}

output "support_email" {
  value = local.email_enabled ? local.mail_from : "(email disabled: set email_domain)"
}
