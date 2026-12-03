# FollowUp Desk: the full DevOps loop, step by step

This guide takes FollowUp Desk through all eight stages of the DevOps lifecycle and into production on AWS:

```
1 Plan → 2 Code → 3 Build → 4 Test → 5 Release → 6 Deploy → 7 Operate → 8 Monitor ─┐
  ▲                                                                                  │
  └──────────────────────── what you learn in Monitor feeds back into Plan ──────────┘
```

Each stage covers: **what it is for**, **what is in the repo**, **do it**, **check**, and an **exercise**. Do them in order.

> **Cost warning.** Stages 1–5 are free. Stage 6 creates real AWS resources costing about **$55/month** plus AI and email usage. The budget alarm in Step 6 emails you before the bill surprises you, and the runbook shows how to pause (≈$30/month) or destroy everything ($0).

---

## Step 0: Set up

| Tool | Check | Used for |
|---|---|---|
| Git, GitHub account, GitHub CLI | `gh auth status` | Repo, issues, Actions |
| Node.js 22 | `node -v` | Running and testing the code |
| Docker Desktop | `docker compose version` | Build stage, local database |
| jq | `jq --version` | Smoke test |
| AWS account + AWS CLI v2 | `aws sts get-caller-identity` | Step 6 onwards |
| Terraform ≥ 1.10 | `terraform version` | Step 6 onwards |

Create the repository:

1. Unzip `followup-desk.zip` and open a terminal in the folder.
2. On GitHub, create an **empty** repository called `followup-desk`. Public is best, because branch protection on free accounts only works for public repos.
3. Push it. This first commit is the only one that goes straight to `main`.

```sh
git init -b main
git add .
git commit -m "chore: initial FollowUp Desk code"
git remote add origin https://github.com/<you>/followup-desk.git
git push -u origin main
```

**Check:** the **Actions** tab shows a **CI** run with five jobs. They should all go green in about 6 minutes.

---

## Step 1: Plan

**What it is for:** deciding what to build, how you'll know it's done, and how work flows. Everything is written down so it can be reviewed and changed.

| In the repo | Purpose |
|---|---|
| `docs/PLAN.md` | Problem, users, conversation flow, 11 user stories with acceptance criteria, architecture decisions with trade-offs, milestones |
| `scripts/create-issues.sh` | Turns the stories into GitHub issues with labels and a milestone |
| `.github/ISSUE_TEMPLATE/`, `pull_request_template.md` | Every issue has testable criteria; every PR has a checklist, including a prompt-safety check |
| `.github/dependabot.yml` | Weekly update PRs for npm, GitHub Actions, the Docker base image and Terraform providers |

**Do it**

1. Read `docs/PLAN.md`, especially the **architecture decisions** table. Each row is a choice with a trade-off. Being able to explain those trade-offs is what interviews test.
2. Create the backlog:
   ```sh
   ./scripts/create-issues.sh
   ```
3. Make a project board (Profile → Projects → New → Board) and add the issues. Stories 1–11 are already built, so move them to **Done** once CI is green.
4. Protect `main`: **Settings → Rules → Rulesets → New branch ruleset**.
   - Target the default branch.
   - Turn on **Require a pull request**, **Block force pushes**, and **Require status checks**: the five CI jobs (Backend, Frontend, Infrastructure, Security scan, Docker image).
5. Create the deploy gate: **Settings → Environments → New environment** named `production`.
   - Add yourself under **Required reviewers**.
   - Under **Deployment branches and tags**, choose **Selected** and add the branch rule `main`. (A deploy started automatically after a release runs from `main`, and so does a manual one; feature branches can never deploy.)

**Check:** a direct `git push` to `main` is refused, and the `production` environment exists.

**Exercise:** write the next story with the feature template, for example *"WhatsApp channel"* or *"Agent can see the customer's previous requests"*. Give it acceptance criteria someone could test.

---

## Step 2: Code

**What it is for:** small, reviewable changes, built so they are easy to test.

### Run it locally

```sh
docker compose up -d db
cd backend && npm ci && cp ../.env.example .env && npm run migrate && npm run dev
# new terminal
cd frontend && npm ci && npm run dev
```

Then:

- Open <http://localhost:5173/support> and ask a question.
- Open <http://localhost:5173/login> and sign in as `admin@example.com` / `admin-password-123`.

Locally, the AI is a fake that follows the same rules as the real prompt using keywords, so you can try every path for free:

- Delivery or payment questions get answers.
- "refund" or "speak to a person" escalates.
- "thanks, sorted" resolves.

To try inbound email, simulate one: `curl -X POST localhost:3000/api/dev/inbound-email -H 'content-type: application/json' -d '{"from":"ada@example.com","name":"Ada","subject":"Delivery","text":"How much is delivery?"}'`. Then look at what was "sent" with `curl localhost:3000/api/dev/outbox | jq`. These dev routes don't exist in production.

### Tour of the code: the ideas worth learning

| File | Idea |
|---|---|
| `backend/src/ai/prompts.ts` | **Prompts are code.** They're versioned (`PROMPT_VERSION`), reviewed in PRs and tested. The rules say when to escalate, never promise refunds, and treat customer text as data to resist prompt injection. |
| `backend/src/ai/bedrock.ts` | **The model returns data, the app decides.** Converse API with a forced `respond` tool: the model must return `{action, reply, reason}`, which Zod validates. Anything else is treated as a failure, and the request goes to a human. |
| `backend/src/services/conversation.ts` | **One safe entry point.** `respond()` claims the request so two processes can't answer at once, handles new messages that arrive while the AI is thinking, and escalates politely on AI or email failure. |
| `backend/src/services/followups.ts` | **Exactly-once follow-ups.** A row keyed `(request, cycle, number)` means five schedulers running together still send one email. Respects business hours in the business's time zone. Closes politely after the last follow-up. |
| `backend/src/email/sns.ts` | **Never trust a webhook.** Every inbound email is checked against Amazon's signature, certificate host, topic and age before it's used. |
| `backend/src/email/inbound.ts` | Threading via `reply+<token>@` addresses, stripping of quoted replies, and refusal to answer auto-replies or bounces (no robot email loops). |
| `backend/src/lib/log.ts` | **Logs that become metrics.** JSON logs plus CloudWatch Embedded Metric Format: one `console.log` produces a real CloudWatch metric. |
| `backend/src/config.ts` | **12-factor config.** Everything comes from environment variables, and secrets have no defaults in production. |
| `backend/src/server.ts` | **Graceful shutdown.** On `SIGTERM` (ECS stopping a task), stop taking requests, finish in-flight work, then exit. |

### The workflow for every change

```sh
git switch main && git pull
git switch -c feature/12-whatsapp-channel
# write a failing test → make it pass → small commits (feat:, fix:, test:, docs:)
git push -u origin feature/12-whatsapp-channel
gh pr create --fill          # "Closes #12", fill in the checklist
```

Wait for green CI, read your own diff, then squash and merge.

**Exercise:** add a knowledge-base entry from the dashboard ("Gift cards: available from ₦5,000") and ask the chat about it. Then make a code change through a PR: for example, add a `maxLength` hint under the chat box.

---

## Step 3: Build

**What it is for:** one immutable artifact, the Docker image. It's built once, tested, then the same image is shipped.

The root `Dockerfile` has four stages:

1. Build the React app.
2. Compile the TypeScript API.
3. Install production dependencies only.
4. A small runtime that runs as the non-root `node` user, with a health check, the version baked in (`APP_VERSION`), Amazon's RDS certificate bundle, and the built frontend served by the API.

On start, the image runs migrations (guarded by an advisory lock, so two containers starting together are safe) and then the server.

```sh
docker compose build
docker images | grep followup-desk
docker compose up -d --wait
docker compose exec app whoami          # node, not root
docker compose exec app wget -qO- localhost:3000/healthz
docker compose logs -f app              # JSON logs; EMF metric lines start with {"_aws":
```

**Exercise:** change a word in `frontend/src/pages/SupportPage.tsx` and rebuild. Notice which layers come from the cache. Why does the Dockerfile copy `package.json` and run `npm ci` before copying the source?

---

## Step 4: Test

**What it is for:** finding out automatically, on every push, whether anything broke, before it reaches `main` or customers.

| Level | Where | What it proves |
|---|---|---|
| Static | `tsc`, `oxlint`, `terraform fmt/validate`, ShellCheck | Types, common mistakes, valid infrastructure |
| Unit (backend, 15) | `test/unit.test.ts` | Business hours across time zones, email parsing and MIME round-trip, SNS signature checks (tampering, foreign topics, fake cert hosts, replays), prompt rules, model-output validation |
| AWS adapters (4) | `test/aws-adapters.test.ts` | The exact Bedrock Converse request (model, system prompt, forced tool) and SES raw email, with the SDK intercepted |
| Integration (40) | `test/chat`, `followups`, `email`, `agent`, `static` | The real API on real PostgreSQL: chat flows, escalation, AI failure, reply limits, rate limits, follow-up timing, business hours, **5 schedulers at once still send one email**, retries, inbound email threading, duplicates, loops, agent take-over and hand-back, settings validation |
| Frontend (7) | `src/**/*.test.ts(x)` | Chat page: optimistic message, typing indicator, errors keep your text, escalation banner; API client |
| Infrastructure (3) | `infra/tests/plan.tftest.hcl` | Plans the whole AWS stack against a mocked AWS: secrets never in the task definition, private encrypted DB, immutable images, circuit-breaker rollback, HTTPS and email wiring when a domain is set |
| System | `scripts/smoke-test.sh` via Compose | The real image: health, version, page loads, a customer gets an AI reply, agent API protected |
| Security | Trivy | Secrets in the repo and vulnerable dependencies (blocking); image CVEs (blocking on fixable critical); Terraform and Dockerfile misconfigurations (report) |

```
push ─┬─ Backend ──────┐
      ├─ Frontend ─────┴─► Docker image + Compose + smoke test + image scan
      ├─ Infrastructure (fmt, validate, terraform test, ShellCheck)
      └─ Security scan
```

**Exercise: watch CI catch a mistake.** On a branch, delete the `refund` keyword from the escalation rule in `backend/src/ai/fake.ts` and push. Read which tests fail and why. Then close the PR.

**Exercise 4: misconfigurations.** Open the *Security scan* job log and read the Terraform findings. Some are deliberate trade-offs (public task IPs instead of a NAT gateway). Others are worth fixing, such as enabling ALB access logs. Fix one, and record the deliberate ones in a `.trivyignore` file with a comment explaining why.

---

## Step 5: Release

**What it is for:** turning a green commit into a named, immutable version you can deploy, find and roll back to.

`release.yml` runs when you push a `v*.*.*` tag:

1. Checks the tag matches both `package.json` versions.
2. Re-runs the whole CI on that commit.
3. Builds the image and pushes it to **Amazon ECR** as `0.1.0` and `sha-<commit>`. ECR tags are **immutable**: `0.1.0` can never be overwritten.
4. Creates a GitHub Release with notes.

It needs AWS, so you'll do your first release during Step 6.

The rules worth keeping:

- Use [Semantic Versioning](https://semver.org) and `./scripts/bump-version.sh 0.2.0`.
- Update the CHANGELOG.
- Never reuse a tag. A bad release gets fixed in the next patch version.

---

## Step 6: Deploy to AWS

**What it is for:** running the released image for real, safely and repeatably. The infrastructure is code (Terraform). Deploys are automatic but gated by your approval, checked by a smoke test, and rolled back if they fail.

### 6.1 One-time AWS preparation

1. **Sign in from your terminal.** Use an IAM Identity Center user or an admin IAM user for *your laptop only*; GitHub will use OIDC instead. Check with `aws sts get-caller-identity`.
2. **Choose a region.** The default is `us-east-1`. It must have Bedrock (with the model you choose) and, for inbound email, SES receiving.
3. **Turn on Claude in Bedrock:** AWS console → **Amazon Bedrock** → **Model access**, then enable **Anthropic Claude Haiku 5.5**. The first time, AWS asks for a short use-case form.

### 6.2 Terraform state bucket (once)

```sh
cd infra/bootstrap
terraform init
terraform apply                       # creates followup-desk-tfstate-<account id>
terraform output -raw backend_config > ../backend.hcl
```

Terraform's state, its record of what exists in AWS, now lives in a private, encrypted, versioned S3 bucket, with locking so two applies can't clash.

### 6.3 Create the infrastructure

```sh
cd infra
cp terraform.tfvars.example terraform.tfvars     # set github_repo, admin_email, alarm_email
terraform init -backend-config=backend.hcl
terraform plan -out tfplan                        # read it: ~60 resources
terraform apply tfplan                            # ~10–15 minutes (the database is the slow part)
```

This creates the VPC, ALB, ECS cluster and service, RDS, ECR, secrets, IAM roles (including the GitHub OIDC role), and the alarms, dashboard and budget. The ECS service starts with **0 tasks**, because there's no image yet.

Then:

- **Confirm the email** AWS sends to `alarm_email` ("AWS Notification - Subscription Confirmation"). Without this, no alarms reach you.
- Run `terraform output github_variables` and add each value in GitHub: **Settings → Secrets and variables → Actions → Variables**. These are not secrets: the role can only be used by your repo, from tags or the approved `production` environment.

### 6.4 First release and deploy

```sh
git switch main && git pull
gh run list --branch main --limit 1               # CI must be green
git tag -a v0.1.0 -m "FollowUp Desk 0.1.0"
git push origin v0.1.0
```

1. **Release** runs: CI again, image to ECR, GitHub Release.
2. **Deploy** starts and waits. Open it and click **Review deployments → Approve**.
3. Deploy takes Terraform's task definition, swaps in `…/followup-desk:0.1.0`, scales to `ECS_DESIRED_COUNT`, waits for the tasks to be healthy behind the load balancer, then runs `smoke-test.sh` against the live URL with `EXPECTED_VERSION=0.1.0`.

**Check:**

```sh
terraform output app_url                          # open <url>/support and chat; the reply now comes from Claude
eval "$(terraform output -raw admin_password_command)"   # the admin password, from Secrets Manager
```

Sign in at `<url>/login`. Your chat is in the inbox, next to one from "Smoke Test": every deploy leaves one, so you can see the live check really happened. Resolve them whenever you like.

### 6.5 Email (optional, when you have a domain)

1. Set `email_domain = "help.yourdomain.com"` (and `domain_name` / `route53_zone_id` for HTTPS) in `terraform.tfvars`, then run `terraform apply`. If your DNS isn't in Route 53, `terraform output email_dns_records` lists the records to create yourself.
2. Wait for SES to show the domain as **Verified** (minutes to an hour).
3. **SES sandbox:** new accounts can only send to verified addresses. Verify your own address in SES to test, and request **production access** in the SES console before real customers use it.
4. Turn on receiving: set `enable_inbound_email = true` and `terraform apply`. SNS sends a subscription confirmation, and the running app confirms it. Check the logs for `sns subscription confirmed`.
5. Run the **Deploy** workflow by hand with the same version, so the app picks up the new topic setting.
6. Email `support@help.yourdomain.com`. The AI replies in the same thread, and your reply continues the conversation.

### Every release after this

Merge PRs → bump version and CHANGELOG in a PR → tag → approve deploy. **Rolling back** means running **Deploy** by hand with the previous version. If new tasks fail their health checks, ECS's circuit breaker rolls back by itself. If the smoke test fails, the workflow puts the previous task definition back.

**Exercise:** release `v0.1.1` with a one-word change. During the deploy, open the ECS service's **Deployments** tab and watch the new task start before the old one stops (minimum healthy 100%).

---

## Step 7: Operate

**What it is for:** keeping it running, day to day. The runbook ([docs/RUNBOOK.md](RUNBOOK.md)) has the exact commands for:

- reading logs and getting a shell in a container
- scaling, and pausing to save money
- rolling back
- rotating secrets
- restoring the database from a backup
- changing the AI model
- what to do for each alarm
- tearing everything down

**Exercise:** do a game day.

1. In the dashboard settings, switch the AI off, then start a chat. What happens?
2. Switch it back on. In AWS, change `BEDROCK_MODEL_ID` to a model you don't have access to (run `terraform apply`, then **Deploy**), chat, and watch requests escalate politely and the **ai-errors** alarm email arrive.
3. Put it back. Write down what you saw in a short "post-incident" note.

---

## Step 8: Monitor

**What it is for:** knowing it's working, and learning what to build next.

- **Dashboard:** `terraform output dashboard_url` shows conversations, AI replies, escalations, follow-ups sent, auto-closed, AI latency (p50/p90), errors, load balancer traffic, app and database load, and recent error logs.
- **Alarms** email you for:
  - server errors
  - unhealthy tasks
  - slow responses
  - high CPU or memory
  - database CPU and storage
  - AI errors
  - failed follow-ups
  - SES send errors
  - bursts of error logs
  - the scheduler stopping
- **Budget** emails at 80% of actual spend and when the forecast passes 100%.
- **Inside the app:** the inbox stats show what agents need. Each AI message shows *why* the AI chose to reply, resolve or escalate.

**Closing the loop:** once a week, filter the inbox to **Escalated** and read the reasons. "Not covered by the knowledge base" means a knowledge entry to write. A pattern of the same question means a product fix. Turn each finding into an issue in **Plan**. That loop is the point of DevOps.
