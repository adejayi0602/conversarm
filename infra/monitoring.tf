# Monitor: alarms email you when something is wrong; the dashboard shows how things are going; the budget protects your wallet.
# App metrics (namespace FollowUpDesk) come from the app's own log lines in CloudWatch Embedded Metric Format.

resource "aws_sns_topic" "alarms" {
  name = "${local.name}-alarms"
}

resource "aws_sns_topic_subscription" "alarm_email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email # AWS emails a confirmation link: click it, or no alarms arrive
}

locals {
  alb_dims = { LoadBalancer = aws_lb.main.arn_suffix, TargetGroup = aws_lb_target_group.app.arn_suffix }
  ecs_dims = { ClusterName = aws_ecs_cluster.main.name, ServiceName = aws_ecs_service.app.name }
  app_dims = { Service = "followup-desk" }
  alarm    = [aws_sns_topic.alarms.arn]

  # name => [namespace, metric, statistic, comparison, threshold, periods, period seconds, dimensions, missing data, description]
  alarms = {
    "alb-5xx"           = ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "Sum", ">", 5, 1, 300, local.alb_dims, "notBreaching", "More than 5 server errors in 5 minutes."]
    "unhealthy-tasks"   = ["AWS/ApplicationELB", "UnHealthyHostCount", "Maximum", ">", 0, 3, 60, local.alb_dims, "notBreaching", "A task has been failing health checks for 3 minutes."]
    "slow-responses"    = ["AWS/ApplicationELB", "TargetResponseTime", "p90", ">", 15, 3, 300, local.alb_dims, "notBreaching", "90% of requests are slower than 15 s (AI replies included)."]
    "ecs-cpu-high"      = ["AWS/ECS", "CPUUtilization", "Average", ">", 85, 3, 300, local.ecs_dims, "notBreaching", "App CPU above 85% for 15 minutes: scale up."]
    "ecs-memory-high"   = ["AWS/ECS", "MemoryUtilization", "Average", ">", 85, 3, 300, local.ecs_dims, "notBreaching", "App memory above 85% for 15 minutes."]
    "db-cpu-high"       = ["AWS/RDS", "CPUUtilization", "Average", ">", 80, 3, 300, { DBInstanceIdentifier = aws_db_instance.main.identifier }, "notBreaching", "Database CPU above 80% for 15 minutes."]
    "db-storage-low"    = ["AWS/RDS", "FreeStorageSpace", "Minimum", "<", 2147483648, 1, 300, { DBInstanceIdentifier = aws_db_instance.main.identifier }, "notBreaching", "Less than 2 GB of database storage left."]
    "ai-errors"         = ["FollowUpDesk", "AiError", "Sum", ">=", 3, 1, 300, local.app_dims, "notBreaching", "The AI failed 3+ times in 5 minutes: check Bedrock access, quotas and the model ID. Requests are being escalated to humans."]
    "followups-failing" = ["FollowUpDesk", "FollowUpFailed", "Sum", ">=", 1, 1, 900, local.app_dims, "notBreaching", "A follow-up could not be sent."]
    "email-send-errors" = ["FollowUpDesk", "EmailSendError", "Sum", ">=", 1, 1, 900, local.app_dims, "notBreaching", "SES refused an email: check SES sandbox status, sending quota and domain verification."]
    "error-logs"        = ["FollowUpDesk", "ErrorLogLines", "Sum", ">=", 10, 1, 300, local.app_dims, "notBreaching", "10+ error log lines in 5 minutes."]
    # WorkerRun is emitted every minute by the scheduler. No data = follow-ups have stopped (or nothing is deployed yet).
    "scheduler-stopped" = ["FollowUpDesk", "WorkerRun", "Sum", "<", 1, 3, 300, local.app_dims, "breaching", "The follow-up scheduler hasn't run for 15 minutes. Expected until the first deploy."]
  }
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = each.value[9]
  namespace           = each.value[0]
  metric_name         = each.value[1]
  statistic           = startswith(each.value[2], "p") ? null : each.value[2]
  extended_statistic  = startswith(each.value[2], "p") ? each.value[2] : null
  comparison_operator = { ">" = "GreaterThanThreshold", ">=" = "GreaterThanOrEqualToThreshold", "<" = "LessThanThreshold" }[each.value[3]]
  threshold           = each.value[4]
  evaluation_periods  = each.value[5]
  period              = each.value[6]
  dimensions          = each.value[7]
  treat_missing_data  = each.value[8]
  alarm_actions       = local.alarm
  ok_actions          = local.alarm
}

# Count error log lines ({"level":"error",...}) as a metric.
resource "aws_cloudwatch_log_metric_filter" "errors" {
  name           = "${local.name}-error-lines"
  log_group_name = aws_cloudwatch_log_group.app.name
  pattern        = "{ $.level = \"error\" }"
  metric_transformation {
    name          = "ErrorLogLines"
    namespace     = "FollowUpDesk"
    value         = "1"
    default_value = "0"
    dimensions    = { Service = "$.service" }
    unit          = "Count"
  }
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = local.name
  dashboard_body = jsonencode({
    widgets = [
      { type = "text", x = 0, y = 0, width = 24, height = 1, properties = { markdown = "# FollowUp Desk — ${var.environment}" } },
      {
        type = "metric", x = 0, y = 1, width = 8, height = 6
        properties = {
          title   = "Conversations", region = local.region, stat = "Sum", period = 3600
          metrics = [["FollowUpDesk", "RequestCreated", "Service", "followup-desk"], [".", "AiReply", ".", "."], [".", "Escalation", ".", "."]]
        }
      },
      {
        type = "metric", x = 8, y = 1, width = 8, height = 6
        properties = {
          title   = "Follow-ups", region = local.region, stat = "Sum", period = 3600
          metrics = [["FollowUpDesk", "FollowUpSent", "Service", "followup-desk"], [".", "AutoClosed", ".", "."], [".", "FollowUpFailed", ".", "."]]
        }
      },
      {
        type = "metric", x = 16, y = 1, width = 8, height = 6
        properties = {
          title = "AI latency (ms) and errors", region = local.region, period = 300
          metrics = [
            ["FollowUpDesk", "AiLatency", "Service", "followup-desk", { stat = "p50", label = "p50" }],
            ["...", { stat = "p90", label = "p90" }],
            [".", "AiError", ".", ".", { stat = "Sum", yAxis = "right", label = "errors" }],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 7, width = 8, height = 6
        properties = {
          title = "Load balancer", region = local.region, stat = "Sum", period = 300
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", aws_lb.main.arn_suffix],
            [".", "HTTPCode_Target_5XX_Count", ".", "."],
            [".", "HTTPCode_Target_4XX_Count", ".", "."],
          ]
        }
      },
      {
        type = "metric", x = 8, y = 7, width = 8, height = 6
        properties = {
          title = "App CPU and memory (%)", region = local.region, stat = "Average", period = 300
          metrics = [
            ["AWS/ECS", "CPUUtilization", "ClusterName", aws_ecs_cluster.main.name, "ServiceName", aws_ecs_service.app.name],
            [".", "MemoryUtilization", ".", ".", ".", "."],
          ]
        }
      },
      {
        type = "metric", x = 16, y = 7, width = 8, height = 6
        properties = {
          title = "Database", region = local.region, stat = "Average", period = 300
          metrics = [
            ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", aws_db_instance.main.identifier],
            [".", "DatabaseConnections", ".", ".", { yAxis = "right" }],
          ]
        }
      },
      {
        type = "log", x = 0, y = 13, width = 24, height = 6
        properties = {
          title  = "Recent errors"
          region = local.region
          query  = "SOURCE '${aws_cloudwatch_log_group.app.name}' | fields @timestamp, msg, error, path | filter level = 'error' | sort @timestamp desc | limit 50"
          view   = "table"
        }
      },
    ]
  })
}

# Cost guard-rail: email when the month's forecast spend goes over the budget.
resource "aws_budgets_budget" "monthly" {
  name         = "${local.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alarm_email]
  }
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alarm_email]
  }
}
