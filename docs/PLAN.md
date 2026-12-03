# FollowUp Desk: plan

## Problem

Small businesses lose customers in the gap between "I asked a question" and "someone got back to me". Requests sit unanswered, or the business answers once and never checks whether the customer was actually helped.

## Goal

An AI customer-service desk that:

1. **Answers** a customer's request straight away by email or web chat, using the business's own knowledge base.
2. **Follows up softly** when the customer goes quiet ("Just checking in — did that sort out your delivery question?"), a limited number of times, only during business hours, then closes politely.
3. **Hands over to a human** when it should: the customer asks for a person, is upset, wants a refund or exception, or the AI isn't confident.
4. Gives agents a **dashboard** to see every conversation, take over, reply, resolve, and hand back to the AI.

Built to practise the full DevOps loop on AWS: Plan → Code → Build → Test → Release → Deploy → Operate → Monitor.

## Users

| Who | Wants |
|---|---|
| Customer | A quick, correct answer; not to be pestered; a real person when it matters |
| Support agent | Only the conversations that need a human; full history when taking over |
| Business owner | Fewer lost customers; control over tone, timing and what the AI may say |
| Engineer (you) | Safe, repeatable releases; to know when it breaks before customers do |

## How a conversation flows

```
Customer emails support@ or opens the chat page
        │
        ▼
Request created (status: open) ──► AI answers using the knowledge base
        │                              │
        │                 ┌────────────┼──────────────┐
        │                 ▼            ▼              ▼
        │            reply sent   resolved      escalated to a human
        │        (waiting_on_customer)            (agent notified)
        │                 │
        │      no reply after N business hours
        │                 ▼
        │       soft follow-up #1, #2 … (max M)
        │                 │
        │      still nothing after the last one ──► closed politely (resolved)
        │
        └── customer replies at any point ──► AI answers again (back to the top)
```

Statuses: `open` (customer spoke last; we owe a reply), `waiting_on_customer` (we spoke last; follow-ups may run), `escalated` (a human must act; the AI stays out), `resolved`.

## User stories (v0.1.0)

Each becomes one GitHub issue (`scripts/create-issues.sh`). Done means: acceptance criteria covered by automated tests, CI green, docs updated.

| # | Story | Acceptance criteria |
|---|---|---|
| 1 | As a customer I can start a chat from the support page | Name, email and question create a request; the AI's answer appears within seconds; I get a private link to come back to the conversation |
| 2 | As a customer I can email support and get an answer by email | An email to the support address creates a request (or continues one if I reply to a thread); the AI's reply arrives by email in the same thread |
| 3 | As a customer I get a gentle follow-up if I go quiet | After the configured delay, during business hours only, I receive a short, friendly check-in that refers to my request; at most the configured number; then the conversation closes politely |
| 4 | As a customer I reach a human when I need one | Asking for a person, a refund or an exception, or being upset, escalates the request; the AI tells me a person will reply and then stops answering |
| 5 | As an agent I sign in and see the queue | List of requests filtered by status, newest activity first; escalated ones stand out |
| 6 | As an agent I can take over a conversation | Read the full thread; reply (sent by the customer's channel); resolve; hand back to the AI; turn the AI off for one request |
| 7 | As the owner I control the AI | Edit the knowledge base; set business name, tone, follow-up delay, max follow-ups, business hours and time zone; switch the AI off globally |
| 8 | As the owner I see how it's doing | Counts of open, waiting, escalated and resolved requests, follow-ups sent and AI escalations |
| 9 | As the team every change is checked | CI: type checks, lint, unit and integration tests, container build and scan, Terraform validate, secret scan, smoke test |
| 10 | As the team we release and deploy safely | Tag → versioned image in ECR → manual approval → ECS deploy with health checks and automatic rollback → smoke test against the live URL |
| 11 | As the team we know when it breaks | CloudWatch alarms (5xx, unhealthy tasks, database, AI errors, no follow-ups sent) email the team; a dashboard shows the key numbers |

## Out of scope for v0.1

WhatsApp and SMS, file attachments, multiple businesses in one deployment (multi-tenancy), agent roles and permissions, analytics beyond simple counts, a vector database (the knowledge base is small enough to send whole).

## Architecture decisions

| Decision | Choice | Why | Trade-off |
|---|---|---|---|
| AI model | Claude Haiku 5.5 on Amazon Bedrock (configurable) | Stays inside AWS; IAM role instead of an API key; fast and cheap for support replies | Switch to Sonnet 5.5 for harder questions by changing one variable |
| Structured AI output | Bedrock Converse API with one forced tool (`respond`) | The model must return `{ action, reply, reason }`, so the app, not the model, decides what happens | Slightly more prompt engineering |
| Compute | One container on ECS Fargate behind an ALB | No servers to patch; rolling deploys with automatic rollback | ~$15/month per always-on task |
| Frontend | Built into the same image, served by the API | One image, one service, one deploy; no CORS | Can't scale frontend separately (not needed) |
| Database | RDS PostgreSQL 16, `db.t4g.micro`, password managed by Secrets Manager | Managed backups and patching; nobody ever sees the password | ~$15/month |
| Follow-up scheduler | Inside the app, every minute, guarded by a Postgres advisory lock and a unique `(request, number)` row | Simple; safe with several tasks running; no extra AWS service | EventBridge Scheduler + a separate task is the next step at scale |
| Email | Amazon SES: send with SESv2; receive with a receipt rule → SNS → HTTPS webhook | Fully AWS; replies thread with `reply+<token>@` addresses | SES starts in sandbox mode (verified recipients only) until you request production access |
| Networking | Public subnets for tasks (security group allows only the ALB), private subnets for RDS, no NAT gateway | Saves ~$32/month for a learning project | Production would put tasks in private subnets with NAT or VPC endpoints |
| Infrastructure | Terraform, state in S3 with native locking | Reviewable, repeatable, destroyable | |
| CI/CD auth to AWS | GitHub OIDC → IAM role, scoped to this repository | No long-lived AWS keys stored in GitHub | One-time setup |
| Monitoring | CloudWatch Logs, metrics from structured logs (EMF), alarms → SNS email, dashboard | No extra services or agents | |

## Milestones

| Release | Contents |
|---|---|
| v0.1.0 | Stories 1–11, deployed to AWS |
| v0.2.0 | WhatsApp channel; staging environment |
| v0.3.0 | Agent roles; CSV import of customers and requests; private subnets with VPC endpoints |

## Ways of working

Same as Wallet Lab: short-lived branches (`feature/<issue>-<name>`), pull requests with green CI, squash-merge, Conventional Commits, Semantic Versioning, CHANGELOG under *Unreleased*, `main` protected.
