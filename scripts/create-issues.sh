#!/usr/bin/env bash
# Creates labels, the v0.1.0 milestone and the backlog from docs/PLAN.md as GitHub issues.
# Needs the GitHub CLI signed in (gh auth login). Run once from the repo root.
set -euo pipefail

label() { gh label create "$1" --color "$2" --description "$3" --force >/dev/null; }
label backend  1d76db "API, database, scheduler"
label frontend 5319e7 "Dashboard and chat page"
label ai       d93f0b "Prompts, model, AI behaviour"
label email    0052cc "SES sending and receiving"
label devops   0e8a16 "CI/CD, AWS, Terraform, monitoring"

gh api "repos/{owner}/{repo}/milestones" -f title="v0.1.0" >/dev/null 2>&1 || true

gh issue create --milestone v0.1.0 --label "backend,frontend" --title "Customer can start a chat from the support page" --body '**Acceptance criteria**
- [ ] Name, email and question create a request
- [ ] the AI'"'"'s answer appears within seconds
- [ ] customer gets a private link to return'
gh issue create --milestone v0.1.0 --label "backend,email" --title "Customer can email support and get an answer by email" --body '**Acceptance criteria**
- [ ] Email to the support address creates or continues a request
- [ ] AI reply arrives in the same email thread'
gh issue create --milestone v0.1.0 --label "backend,ai" --title "Soft follow-up when the customer goes quiet" --body '**Acceptance criteria**
- [ ] After the configured delay, during business hours only
- [ ] refers to the request
- [ ] at most N
- [ ] then closes politely'
gh issue create --milestone v0.1.0 --label "backend,ai" --title "Escalate to a human when needed" --body '**Acceptance criteria**
- [ ] Asking for a person, refund or exception, or being upset escalates
- [ ] AI says a person will reply and stops'
gh issue create --milestone v0.1.0 --label "backend,frontend" --title "Agent sign-in and request queue" --body '**Acceptance criteria**
- [ ] Requests filtered by status, newest activity first
- [ ] escalated ones stand out'
gh issue create --milestone v0.1.0 --label "backend,frontend" --title "Agent can take over a conversation" --body '**Acceptance criteria**
- [ ] Read thread
- [ ] reply by customer'"'"'s channel
- [ ] resolve
- [ ] hand back to AI
- [ ] switch AI off per request'
gh issue create --milestone v0.1.0 --label "backend,frontend" --title "Owner controls the AI" --body '**Acceptance criteria**
- [ ] Knowledge base editor
- [ ] business name, tone, follow-up delay, max follow-ups, business hours, time zone
- [ ] global AI switch'
gh issue create --milestone v0.1.0 --label "backend,frontend" --title "Owner sees how it's doing" --body '**Acceptance criteria**
- [ ] Counts by status, follow-ups sent, AI escalations'
gh issue create --milestone v0.1.0 --label "devops" --title "CI checks every change" --body '**Acceptance criteria**
- [ ] Type checks, lint, unit and integration tests, image build and scan, Terraform validate, secret scan, smoke test'
gh issue create --milestone v0.1.0 --label "devops" --title "Release and deploy safely to AWS" --body '**Acceptance criteria**
- [ ] Tag → image in ECR → approval → ECS deploy with health checks and rollback → live smoke test'
gh issue create --milestone v0.1.0 --label "devops" --title "Alarms and dashboard" --body '**Acceptance criteria**
- [ ] CloudWatch alarms for 5xx, unhealthy tasks, database, AI errors, follow-ups stalled
- [ ] dashboard'

echo "Done: gh issue list --milestone v0.1.0"
