# Amazon SES for support email, on its own (sub)domain so your normal mailbox is untouched.
#   Sending:   support@<email_domain>, DKIM-signed. New SES accounts are in the "sandbox" and can only send to verified
#              addresses until you request production access in the SES console.
#   Receiving: MX record → SES → receipt rule → SNS topic → HTTPS POST to /webhooks/ses-inbound (signature checked).
#              Emails bigger than 150 KB don't fit in an SNS message and are dropped (use an S3 action for attachments).

resource "aws_ses_domain_identity" "domain" {
  count  = local.email_enabled ? 1 : 0
  domain = var.email_domain
}

# Easy DKIM: AWS generates three keys; publishing their CNAME records verifies the domain.
resource "aws_ses_domain_dkim" "domain" {
  count  = local.email_enabled ? 1 : 0
  domain = aws_ses_domain_identity.domain[0].domain
}

locals {
  manage_email_dns = local.email_enabled && var.route53_zone_id != ""
  dkim_tokens      = local.email_enabled ? aws_ses_domain_dkim.domain[0].dkim_tokens : []
}

# DKIM proves our emails really come from the domain, so they don't land in spam.
resource "aws_route53_record" "dkim" {
  count   = local.manage_email_dns ? 3 : 0
  zone_id = var.route53_zone_id
  name    = "${local.dkim_tokens[count.index]}._domainkey.${var.email_domain}"
  type    = "CNAME"
  ttl     = 600
  records = ["${local.dkim_tokens[count.index]}.dkim.amazonses.com"]
}

resource "aws_route53_record" "spf" {
  count   = local.manage_email_dns ? 1 : 0
  zone_id = var.route53_zone_id
  name    = var.email_domain
  type    = "TXT"
  ttl     = 600
  records = ["v=spf1 include:amazonses.com ~all"]
}

resource "aws_route53_record" "dmarc" {
  count   = local.manage_email_dns ? 1 : 0
  zone_id = var.route53_zone_id
  name    = "_dmarc.${var.email_domain}"
  type    = "TXT"
  ttl     = 600
  records = ["v=DMARC1; p=none;"]
}

# ----- Receiving -----

locals {
  inbound_enabled = local.email_enabled && var.enable_inbound_email
}

resource "aws_route53_record" "mx" {
  count   = local.inbound_enabled && var.route53_zone_id != "" ? 1 : 0
  zone_id = var.route53_zone_id
  name    = var.email_domain
  type    = "MX"
  ttl     = 600
  records = ["10 inbound-smtp.${local.region}.amazonaws.com"]
}

resource "aws_sns_topic" "inbound" {
  count = local.inbound_enabled ? 1 : 0
  name  = "${local.name}-inbound-email"
}

resource "aws_sns_topic_policy" "inbound" {
  count = local.inbound_enabled ? 1 : 0
  arn   = aws_sns_topic.inbound[0].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowSESPublish"
      Effect    = "Allow"
      Principal = { Service = "ses.amazonaws.com" }
      Action    = "SNS:Publish"
      Resource  = aws_sns_topic.inbound[0].arn
      Condition = { StringEquals = { "AWS:SourceAccount" = local.account_id } }
    }]
  })
}

# The app confirms this subscription itself when it receives the confirmation message, so the app must be running.
resource "aws_sns_topic_subscription" "inbound" {
  count                           = local.inbound_enabled ? 1 : 0
  topic_arn                       = aws_sns_topic.inbound[0].arn
  protocol                        = local.use_custom_domain ? "https" : "http"
  endpoint                        = "${local.public_url}/webhooks/ses-inbound"
  endpoint_auto_confirms          = false
  confirmation_timeout_in_minutes = 5
}

# Only one receipt rule set can be active per region in an AWS account. If you already use SES receiving,
# add the rule below to your existing set instead.
resource "aws_ses_receipt_rule_set" "main" {
  count         = local.inbound_enabled ? 1 : 0
  rule_set_name = "${local.name}-inbound"
}

resource "aws_ses_active_receipt_rule_set" "main" {
  count         = local.inbound_enabled ? 1 : 0
  rule_set_name = aws_ses_receipt_rule_set.main[0].rule_set_name
}

resource "aws_ses_receipt_rule" "to_app" {
  count         = local.inbound_enabled ? 1 : 0
  name          = "to-followup-desk"
  rule_set_name = aws_ses_receipt_rule_set.main[0].rule_set_name
  recipients    = [var.email_domain] # every address at the domain: support@, reply+<token>@
  enabled       = true
  scan_enabled  = true # spam and virus verdicts, checked by the app

  sns_action {
    topic_arn = aws_sns_topic.inbound[0].arn
    encoding  = "Base64"
    position  = 1
  }

  depends_on = [aws_sns_topic_policy.inbound]
}
