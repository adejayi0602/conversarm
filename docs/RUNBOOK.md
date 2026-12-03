# FollowUp Desk: runbook

Commands assume you're in `infra/` with AWS credentials for the account, and use these shortcuts:

```sh
CLUSTER=$(terraform output -json github_variables | jq -r .ECS_CLUSTER)
SERVICE=app
LOGS=$(terraform output -raw logs_command)
```

## Look at what's happening

| Need | Command |
|---|---|
| Live logs | `eval "$LOGS"` (JSON lines; add `--since 1h` to look back) |
| Only errors | `aws logs tail /ecs/followup-desk-production --since 1h --filter-pattern '{ $.level = "error" }'` |
| What's running | `aws ecs describe-services --cluster $CLUSTER --services $SERVICE --query 'services[0].{running:runningCount,desired:desiredCount,taskDef:taskDefinition,events:events[0:5].message}'` |
| Version live | `curl -s $(terraform output -raw app_url)/healthz` |
| Shell inside a container | `TASK=$(aws ecs list-tasks --cluster $CLUSTER --service-name $SERVICE --query 'taskArns[0]' --output text)` then `aws ecs execute-command --cluster $CLUSTER --task $TASK --container app --interactive --command sh` (needs the Session Manager plugin) |
| Dashboard | `terraform output dashboard_url` |

## Alarms: what each means and what to do

| Alarm | Likely cause | Do this |
|---|---|---|
| `alb-5xx` | App errors, or no healthy tasks | Check error logs. If it started right after a deploy, roll back (below). |
| `unhealthy-tasks` | Tasks failing `/healthz` (crash loop, out of memory) | Look at service events and logs. A bad deploy is rolled back automatically by the circuit breaker. |
| `slow-responses` | Bedrock slow or throttled, database slow | Check the AI latency widget and the database CPU. |
| `ecs-cpu-high` / `ecs-memory-high` | More traffic than one small task can handle | Scale out (below), or raise `task_cpu` / `task_memory` and apply. |
| `db-cpu-high` / `db-storage-low` | Heavy queries, data growth | Slow queries are in the RDS logs. Storage grows by itself up to 50 GB; raise `max_allocated_storage` if needed. |
| `ai-errors` | No model access, wrong model ID, quota, Bedrock outage | Customers are told a person will reply and requests are escalated, so nobody is ignored. Check model access in the Bedrock console, the model ID, and Service Quotas. |
| `followups-failing` / `email-send-errors` | SES sandbox, unverified domain, sending quota, bounce rate | SES console → Account dashboard. Failed follow-ups retry on the next run by themselves. |
| `error-logs` | Anything | Read the errors in the dashboard's *Recent errors* table. |
| `scheduler-stopped` | No tasks running, or the worker is crashing | Expected before the first deploy. Otherwise check running tasks and logs for `worker run failed`. |

## Roll back

GitHub → **Actions → Deploy → Run workflow**, enter the last good version, then approve. Or, without GitHub:

```sh
aws ecs list-task-definitions --family-prefix followup-desk-production --sort DESC --max-items 5
aws ecs update-service --cluster $CLUSTER --service $SERVICE --task-definition followup-desk-production:<good revision>
aws ecs wait services-stable --cluster $CLUSTER --services $SERVICE
```

Database migrations don't roll back. Write them so the previous version still works: add tables and columns, and only remove things in a later release.

## Scale, pause, resume

```sh
aws ecs update-service --cluster $CLUSTER --service $SERVICE --desired-count 2   # more capacity, survives one task dying
aws ecs update-service --cluster $CLUSTER --service $SERVICE --desired-count 0   # pause the app
aws rds stop-db-instance --db-instance-identifier followup-desk-production-db    # pause the DB (AWS restarts it after 7 days)
```

Also set the GitHub variable `ECS_DESIRED_COUNT`, so the next deploy keeps your choice. The scheduler runs in only one task at a time, whatever the count.

## Change settings

| Change | How |
|---|---|
| AI tone, follow-up timing, business hours, knowledge base | Dashboard → Settings / Knowledge base (no deploy needed) |
| AI model | `bedrock_model_id` in `terraform.tfvars` → `terraform apply` → run **Deploy** with the current version. Enable the model in Bedrock first. |
| Any environment variable | Edit `local.container_env` in `ecs.tf` → `terraform apply` → run **Deploy** (deploy always starts from Terraform's latest task definition) |
| Add an agent | `curl -X POST <url>/api/agents -H "authorization: Bearer <your token>" -H 'content-type: application/json' -d '{"name":"Tolu","email":"tolu@…","password":"…"}'` |

## Rotate secrets

```sh
terraform apply -replace=random_password.auth_secret    # signs everyone out
terraform apply -replace=random_password.db             # changes the DB password (brief outage until the deploy below)
```

Then run **Deploy** with the current version so tasks restart with the new values. Rotating `random_password.admin` only matters before the first start, because the admin is created once. Change an existing agent's password in the database.

## Database backups and restore

RDS takes daily snapshots, kept for 7 days, with point-in-time restore. To restore:

1. RDS console → the instance → **Actions → Restore to point in time**.
2. Create the new instance.
3. Point the app at it by changing `DB_HOST` in `ecs.tf`, then `terraform apply` and **Deploy**.
4. Rehearse this once before you need it.

Set `db_deletion_protection = true` once real customers depend on the data.

## Tear everything down

```sh
cd infra && terraform destroy                     # app, database (no final snapshot unless deletion protection is on), images
cd bootstrap && terraform destroy                 # the state bucket: empty it first (aws s3 rm s3://<bucket> --recursive, including versions)
```

The GitHub OIDC provider is removed too, unless it already existed (`create_github_oidc_provider = false`).
