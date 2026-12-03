# InventorySvcLatencyBudgetBurnFast

Requests are succeeding but slowly. More than 14% are over 300ms; the SLO allows
1%.

Users experience this as a sluggish listing page rather than an error, so it
often goes unreported.

## Confirm

Grafana → Inventory SLO → p95 by route. Check whether it's one route or both —
`/cars` slow but `/cars/:id` fine points at the list query or pagination.

## Check

1. **Slow queries.** The parameter group logs anything over 1s:
   ```
   fields @timestamp, @message
   | filter @message like /duration:/
   | sort @timestamp desc
   ```
   in RDS log group `/aws/rds/instance/jimag-<env>-inventory-db/postgresql`.
2. **Is it scaling?** `kubectl -n dev get scaledobject inventory-svc`. If replicas
   are at `maxReplicaCount`, the cap is the constraint — and that cap is set by
   the connection pool, not by capacity. Do not just raise it.
3. **Database CPU.** RDS Performance Insights. A saturated `db.t3.micro` looks
   exactly like this.
4. **S3.** Image endpoints call S3; a slow bucket shows as latency on
   `/cars/:id/images` only.

## Mitigate

Short term: scale up if not at the cap. If at the cap and the database is the
bottleneck, a larger instance class is the lever — `db_instance_class` in the
environment's tfvars.

Longer term: add an index, or cache the list query.

## Escalate

Latency burn rarely needs a 3am page on its own. If it persists past a working
day, raise it as reliability work rather than firefighting it.
