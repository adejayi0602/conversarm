# Changelog

All notable changes are listed here. Format: [Keep a Changelog](https://keepachangelog.com). Versions: [Semantic Versioning](https://semver.org).

## [Unreleased]

## [0.1.0]

### Added
- Customer web chat: start a conversation, get an AI answer from the knowledge base, come back with a private link.
- Email support: inbound email through SES → SNS (signature-verified), threaded replies, duplicate and auto-reply protection.
- Soft follow-ups: configurable delay and count, business hours in the business's time zone, polite auto-close.
- Escalation to humans for refunds, complaints, upset customers, unknown answers, AI failures and reply limits.
- Agent dashboard: queue with filters and search, conversation view, reply, internal notes, take over / hand back, log phone requests.
- Settings and knowledge base editor; weekly stats.
- Claude Haiku 5.5 on Amazon Bedrock with structured tool output; deterministic fake model for tests and local use.
- AWS infrastructure in Terraform: VPC, ALB (+ HTTPS with a domain), ECS Fargate, RDS PostgreSQL, ECR, Secrets Manager, SES, GitHub OIDC role, CloudWatch alarms and dashboard, cost budget.
- CI on every push; release to ECR on version tags; approved deploys with smoke test and automatic rollback.
