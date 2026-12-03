# Secrets are generated here and stored in AWS Secrets Manager. ECS injects them into the container as environment
# variables at start-up; they never appear in GitHub, the image, or the task definition.
# Note: generated values are also in the Terraform state, which is why the state bucket is private and encrypted.

resource "random_password" "auth_secret" {
  length  = 48
  special = false
}

resource "random_password" "admin" {
  length  = 20
  special = false
}

resource "random_password" "db" {
  length  = 32
  special = false # RDS forbids some special characters; long alphanumeric is plenty
}

resource "aws_secretsmanager_secret" "app" {
  name                    = "${local.name}/app"
  description             = "FollowUp Desk application secrets"
  recovery_window_in_days = 0 # delete immediately on destroy, so a re-create with the same name works while learning
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id
  secret_string = jsonencode({
    AUTH_SECRET    = random_password.auth_secret.result
    ADMIN_PASSWORD = random_password.admin.result
    DB_PASSWORD    = random_password.db.result
  })
}
