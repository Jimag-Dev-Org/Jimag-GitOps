# InventorySvcDatabaseConnectionsHigh

Replicas × `connection_limit` is approaching the instance's `max_connections`.

This is the one to take seriously before it fires properly. Exhausting the pool
doesn't degrade the new pods — it fails **every** pod, including healthy ones.
The autoscaler then sees errors, scales up further, and makes it worse.

## The arithmetic

```
maxReplicas ≤ (max_connections − reserved − migration job) ÷ connection_limit ÷ canary surge
```

`db.t3.micro` allows roughly 112. `DATABASE_URL` pins `connection_limit=5`.
During a canary, stable and canary pods both hold connections.

Confirm the real value rather than trusting the estimate:

```sql
SHOW max_connections;
SELECT count(*) FROM pg_stat_activity;
```

## Check

```bash
kubectl -n dev get scaledobject inventory-svc -o jsonpath='{.spec.maxReplicaCount}'
kubectl -n dev get deploy inventory-svc -o jsonpath='{.status.replicas}'
```

Also check nothing else is holding connections — a stuck migration job, or
someone's psql session.

## Mitigate

Do **not** raise `maxReplicaCount` to make the alert stop. That is the failure
mode this alert exists to prevent.

Options, in order of preference:

1. Lower `connection_limit` in the ExternalSecret template. Prisma pools per pod;
   5 is generous for this workload.
2. Move to a larger instance class — `max_connections` scales with memory.
3. Add PgBouncer if pod count genuinely needs to grow beyond what the instance
   supports.

## Escalate

If already at the ceiling and traffic is still rising, scale the database before
scaling the service.
