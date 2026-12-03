# FollowUp Desk

An AI customer-service desk for small businesses. Customers write in by **email** or **web chat**; Claude (on Amazon Bedrock) **answers from the business's knowledge base**, **follows up softly** if the customer goes quiet, and **hands over to a person** when it should. Agents work from a dashboard. It runs on **AWS** (ECS Fargate, RDS, SES), built, tested, released and deployed with **GitHub Actions**.

**Start here:** [docs/GUIDE.md](docs/GUIDE.md) takes you through every DevOps stage (Plan, Code, Build, Test, Release, Deploy, Operate, Monitor) step by step. Day-to-day operations are in [docs/RUNBOOK.md](docs/RUNBOOK.md). The backlog and design decisions are in [docs/PLAN.md](docs/PLAN.md).

## Architecture

```
                 ┌──────────── AWS ─────────────────────────────────────────────────────────┐
 Customer ─chat─►│ ALB (HTTPS) ─► ECS Fargate: app container ──► RDS PostgreSQL (private)    │
 Agent ──web────►│                 │  API + React app + scheduler                            │
                 │                 ├──► Amazon Bedrock (Claude Haiku 5.5)                     │
 Customer ─email►│ SES inbound ─► SNS ─► /webhooks/ses-inbound      SES outbound ◄──┤          │
                 │                 └──► Secrets Manager · CloudWatch Logs/Metrics/Alarms      │
                 └──────────────────────────────────────────────────────────────────────────┘
 GitHub Actions ──OIDC──► ECR (images) ──► ECS deploy (approval, smoke test, rollback)
```

| Folder | What | Stack |
|---|---|---|
| `backend/` | API, AI conversation loop, follow-up scheduler, email in/out | Node 22, TypeScript, Express 5, PostgreSQL 16, Zod, AWS SDK v3, Vitest |
| `frontend/` | Customer chat page and agent dashboard | React 19, React Router, Vite, Vitest + Testing Library, oxlint |
| `infra/` | All AWS resources, with plan tests | Terraform ≥ 1.10, AWS provider 6 |
| `.github/workflows/` | `ci.yml` (every push), `release.yml` (tags), `deploy.yml` (approved) | GitHub Actions, OIDC |
| `scripts/` | Smoke test, issue creation, version bump | Bash |

## Run it on your machine

Needs Docker. AI and email are simulated locally; nothing touches AWS.

```sh
docker compose up --build -d --wait
open http://localhost:8080/support     # customer chat
open http://localhost:8080/login       # agent: admin@example.com / admin-password-123
./scripts/smoke-test.sh                # needs jq
docker compose down -v
```

Try asking about delivery times or payment methods (answered), "I want a refund" (escalated), or "thanks, all sorted" (resolved).

## Develop

```sh
docker compose up -d db                 # PostgreSQL on :5432 (also creates followup_test)
cd backend && npm ci && cp ../.env.example .env && npm run migrate && npm run dev     # API on :3000
cd frontend && npm ci && npm run dev                                                   # http://localhost:5173
```

Checks, the same as CI:

```sh
cd backend  && npm run typecheck && npm test && npm run build
cd frontend && npm run lint && npm run typecheck && npm test && npm run build
cd infra    && terraform fmt -check -recursive && terraform init -backend=false && terraform validate && terraform test
shellcheck scripts/*.sh
```

## API (summary)

| | Endpoint | |
|---|---|---|
| Public | `POST /api/public/chat`, `GET /api/public/chat/:token`, `POST /api/public/chat/:token/messages`, `GET /api/public/info` | Rate-limited |
| Agents | `POST /api/auth/login`, `GET /api/me`, `GET/POST /api/requests`, `GET /api/requests/:id`, `POST /api/requests/:id/{reply,notes,status,ai}`, `GET/PUT /api/settings`, `GET/POST/PUT/DELETE /api/knowledge`, `GET /api/stats`, `POST /api/agents` | Bearer token |
| AWS | `POST /webhooks/ses-inbound` | SNS signature verified |
| Ops | `GET /healthz` (liveness + version), `GET /readyz` (database) | |

## Cost on AWS (rough, us-east-1, light use)

| | Per month |
|---|---|
| Load balancer (incl. public IPs) | ~$22 |
| ECS Fargate, 1 task (0.25 vCPU, 0.5 GB) + public IP | ~$13 |
| RDS db.t4g.micro + 20 GB | ~$15 |
| CloudWatch, Secrets Manager, ECR, Route 53 | ~$5 |
| Bedrock (Haiku 5.5) and SES | pay per use; cents for a few hundred conversations |
| **Total** | **~$55** before AI/email usage |

A budget alarm emails you if the forecast goes over `monthly_budget_usd` (default $80). `terraform destroy` removes everything; see the runbook.
