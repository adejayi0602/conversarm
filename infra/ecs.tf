# Container registry, ECS cluster, task definition and service.
#
# Who changes what:
#   Terraform owns the infrastructure AND the "shape" of the task definition (env vars, secrets, sizes, roles).
#   The GitHub deploy workflow owns WHICH IMAGE runs and HOW MANY copies: it takes the latest task definition,
#   swaps in the new image tag, registers a new revision and updates the service. That's why the service below
#   ignores changes to task_definition and desired_count, so `terraform apply` never rolls back a deploy.

resource "aws_ecr_repository" "app" {
  name                 = var.project
  image_tag_mutability = "IMMUTABLE" # a version tag always means the same image
  force_delete         = !var.db_deletion_protection
  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 30 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 30 }
      action       = { type = "expire" }
    }]
  })
}

resource "aws_ecs_cluster" "main" {
  name = local.name
  setting {
    name  = "containerInsights"
    value = var.container_insights ? "enabled" : "disabled"
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${local.name}"
  retention_in_days = 30
}

# ----- IAM: the execution role starts the container; the task role is what the app itself may do -----

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${local.name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "execution_secrets" {
  name = "read-app-secret"
  role = aws_iam_role.execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = [aws_secretsmanager_secret.app.arn]
    }]
  })
}

resource "aws_iam_role" "task" {
  name               = "${local.name}-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

data "aws_iam_policy_document" "task" {
  statement {
    sid     = "CallClaudeOnBedrock"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [
      "arn:aws:bedrock:${local.region}:${local.account_id}:inference-profile/${var.bedrock_model_id}",
      "arn:aws:bedrock:*::foundation-model/${local.bedrock_base_model}",
      "arn:aws:bedrock:::foundation-model/${local.bedrock_base_model}",
    ]
  }

  dynamic "statement" {
    for_each = local.email_enabled ? [1] : []
    content {
      sid       = "SendEmailFromOurDomain"
      actions   = ["ses:SendEmail", "ses:SendRawEmail"]
      resources = ["arn:aws:ses:${local.region}:${local.account_id}:identity/${var.email_domain}"]
    }
  }

  statement {
    sid = "EcsExecForDebugging" # `aws ecs execute-command` gives a shell inside a running container
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "task" {
  name   = "app-permissions"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task.json
}

# ----- Task definition -----

locals {
  container_env = {
    NODE_ENV          = "production"
    PORT              = "3000"
    DB_HOST           = aws_db_instance.main.address
    DB_PORT           = tostring(aws_db_instance.main.port)
    DB_NAME           = aws_db_instance.main.db_name
    DB_USER           = aws_db_instance.main.username
    DB_SSL_CA         = "/app/rds-ca.pem"
    AWS_REGION        = local.region
    AI_PROVIDER       = "bedrock"
    BEDROCK_MODEL_ID  = var.bedrock_model_id
    MAIL_PROVIDER     = local.email_enabled ? "ses" : "fake"
    MAIL_FROM         = local.mail_from
    INBOUND_DOMAIN    = local.email_enabled ? var.email_domain : "example.com"
    INBOUND_TOPIC_ARN = local.email_enabled && var.enable_inbound_email ? aws_sns_topic.inbound[0].arn : ""
    PUBLIC_BASE_URL   = local.public_url
    ADMIN_EMAIL       = var.admin_email
    WORKER_ENABLED    = "true"
  }
  container_secrets = ["AUTH_SECRET", "ADMIN_PASSWORD", "DB_PASSWORD"]
}

resource "aws_ecs_task_definition" "app" {
  family                   = local.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = "app"
    image        = "${aws_ecr_repository.app.repository_url}:not-deployed-yet" # replaced by the deploy workflow
    essential    = true
    portMappings = [{ containerPort = 3000, protocol = "tcp" }]
    environment  = [for k, v in local.container_env : { name = k, value = v }]
    secrets      = [for k in local.container_secrets : { name = k, valueFrom = "${aws_secretsmanager_secret.app.arn}:${k}::" }]
    healthCheck = {
      command     = ["CMD-SHELL", "wget -qO- http://127.0.0.1:3000/healthz >/dev/null || exit 1"]
      interval    = 15
      timeout     = 5
      retries     = 3
      startPeriod = 30
    }
    stopTimeout = 30
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-region        = local.region
        awslogs-stream-prefix = "app"
      }
    }
  }])
}

# ----- Service -----

resource "aws_ecs_service" "app" {
  name                   = "app"
  cluster                = aws_ecs_cluster.main.id
  task_definition        = aws_ecs_task_definition.app.arn
  desired_count          = 0 # the first deploy sets this (ECS_DESIRED_COUNT in GitHub); nothing can run before an image exists
  launch_type            = "FARGATE"
  enable_execute_command = true
  propagate_tags         = "SERVICE"

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = 3000
  }

  health_check_grace_period_seconds  = 60
  deployment_minimum_healthy_percent = 100 # rolling deploy: start new tasks before stopping old ones
  deployment_maximum_percent         = 200

  # If new tasks keep failing their health checks, ECS stops the deploy and goes back to the last working version.
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  lifecycle {
    ignore_changes = [task_definition, desired_count]
  }

  depends_on = [aws_lb_listener.http]
}
