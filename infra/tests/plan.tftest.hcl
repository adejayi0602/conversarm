# Infrastructure tests: `terraform test` plans the whole stack against a mocked AWS (no account or credentials needed)
# and checks the decisions this code makes. Run in CI on every push.

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_ses_domain_dkim" {
    defaults = { dkim_tokens = ["tok1", "tok2", "tok3"] }
  }
  mock_resource "aws_lb" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/followup/abc"
      dns_name   = "followup-desk-production-123.us-east-1.elb.amazonaws.com"
      arn_suffix = "app/followup/abc"
    }
  }
  # Real-looking ARNs, because the provider validates ARN arguments even in a mocked plan.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-east-1:123456789012:mock" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/mock/abc", arn_suffix = "targetgroup/mock/abc" }
  }
  mock_resource "aws_secretsmanager_secret" {
    defaults = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:mock-AbCdEf" }
  }
  mock_resource "aws_ecr_repository" {
    defaults = { arn = "arn:aws:ecr:us-east-1:123456789012:repository/followup-desk", repository_url = "123456789012.dkr.ecr.us-east-1.amazonaws.com/followup-desk" }
  }
  mock_resource "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:us-east-1:123456789012:cluster/mock", id = "arn:aws:ecs:us-east-1:123456789012:cluster/mock" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:us-east-1:123456789012:task-definition/mock:1" }
  }
  mock_resource "aws_ecs_service" {
    defaults = { id = "arn:aws:ecs:us-east-1:123456789012:service/mock/app" }
  }
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com" }
  }
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn                       = "arn:aws:acm:us-east-1:123456789012:certificate/mock"
      domain_validation_options = [{ domain_name = "support.example.com", resource_record_name = "_x.support.example.com", resource_record_type = "CNAME", resource_record_value = "_y.acm-validations.aws" }]
    }
  }
}
mock_provider "random" {}

variables {
  github_repo = "someone/followup-desk"
  admin_email = "admin@example.com"
  alarm_email = "alerts@example.com"
}

run "minimal_setup_without_domain_or_email" {
  command = plan

  assert {
    condition     = length(aws_lb_listener.https) == 0 && length(aws_acm_certificate.app) == 0
    error_message = "No domain: there should be no HTTPS listener or certificate."
  }
  assert {
    condition     = length(aws_ses_domain_identity.domain) == 0 && length(aws_sns_topic.inbound) == 0
    error_message = "No email domain: no SES resources."
  }
  assert {
    condition     = aws_ecs_service.app.desired_count == 0
    error_message = "The service must start with 0 tasks: there is no image until the first release."
  }
  assert {
    condition     = aws_ecs_service.app.deployment_circuit_breaker[0].rollback
    error_message = "Failed deployments must roll back automatically."
  }
  assert {
    condition     = aws_db_instance.main.publicly_accessible == false && aws_db_instance.main.storage_encrypted
    error_message = "The database must be private and encrypted."
  }
  assert {
    condition     = aws_ecr_repository.app.image_tag_mutability == "IMMUTABLE"
    error_message = "Released image tags must be immutable."
  }
  assert {
    condition     = local.bedrock_base_model == "anthropic.claude-haiku-5-5"
    error_message = "The inference profile prefix should be stripped to get the base model."
  }
  assert {
    condition     = local.container_env["MAIL_PROVIDER"] == "fake"
    error_message = "Without an email domain, the app should run with the fake mailer."
  }
  assert {
    condition     = length(setintersection(keys(local.container_env), toset(["AUTH_SECRET", "ADMIN_PASSWORD", "DB_PASSWORD"]))) == 0 && toset(local.container_secrets) == toset(["AUTH_SECRET", "ADMIN_PASSWORD", "DB_PASSWORD"])
    error_message = "Secrets must come from Secrets Manager (container secrets), never be plain environment variables in the task definition."
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.this) >= 10
    error_message = "Alarms are missing."
  }
}

run "full_setup_with_domain_and_inbound_email" {
  command = plan

  variables {
    domain_name          = "support.example.com"
    route53_zone_id      = "Z123"
    email_domain         = "help.example.com"
    enable_inbound_email = true
    bedrock_model_id     = "eu.anthropic.claude-sonnet-5-5"
  }

  assert {
    condition     = length(aws_lb_listener.https) == 1 && aws_lb_listener.http.default_action[0].type == "redirect"
    error_message = "With a domain: HTTPS listener, and HTTP redirects to HTTPS."
  }
  assert {
    condition     = local.public_url == "https://support.example.com"
    error_message = "The public URL should be the HTTPS domain."
  }
  assert {
    condition     = length(aws_route53_record.dkim) == 3 && length(aws_route53_record.mx) == 1
    error_message = "DKIM and MX records should be created in Route 53."
  }
  assert {
    condition     = alltrue([for a in aws_ses_receipt_rule.to_app[0].sns_action : a.encoding == "Base64"])
    error_message = "The receipt rule must send the raw email Base64-encoded, as the app expects."
  }
  assert {
    condition     = aws_sns_topic_subscription.inbound[0].protocol == "https" && aws_sns_topic_subscription.inbound[0].endpoint == "https://support.example.com/webhooks/ses-inbound"
    error_message = "Inbound email must be delivered over HTTPS to the webhook."
  }
  assert {
    condition     = local.container_env["MAIL_FROM"] == "support@help.example.com" && local.container_env["MAIL_PROVIDER"] == "ses"
    error_message = "The app should send from support@<email_domain> through SES."
  }
  assert {
    condition     = local.bedrock_base_model == "anthropic.claude-sonnet-5-5"
    error_message = "EU inference profile prefix should be stripped too."
  }
}

run "rejects_a_bad_repository_name" {
  command = plan
  variables {
    github_repo = "not a repo"
  }
  expect_failures = [var.github_repo]
}
