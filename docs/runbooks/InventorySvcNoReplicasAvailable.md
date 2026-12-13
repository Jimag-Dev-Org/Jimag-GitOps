# InventorySvcNoReplicasAvailable

The API is down. No pod has passed its readiness probe for 5 minutes.

## Confirm

```bash
kubectl -n dev get pods -l app=inventory-svc
kubectl -n dev describe pod -l app=inventory-svc | tail -30
```

## Check

The pod state usually names the cause.

| State | Meaning |
|---|---|
| `ImagePullBackOff` | Tag doesn't exist in ECR. Check the transformer in the overlay matches a pushed tag. |
| `CrashLoopBackOff` | App exits on start. `kubectl logs --previous`. |
| `Pending` | Nothing can schedule it — no capacity, or a topology spread constraint with `DoNotSchedule`. |
| `Running` but not ready | Readiness probe failing, which for this service means the database. |

Readiness hits `/api/readyz`, which runs `SELECT 1`. If that's failing, the app
is fine and the database is not.

## Mitigate

```bash
# Database unreachable — confirm the secret resolved
kubectl -n dev get externalsecret inventory-db-credentials
kubectl -n dev get secret inventory-db-credentials -o jsonpath='{.data.DATABASE_URL}' | base64 -d | sed 's/:[^:@]*@/:***@/'
```

An ExternalSecret stuck in `SecretSyncedError` means IRSA — check the
ServiceAccount annotation matches the role, and that the role trusts this
cluster's OIDC provider.

Bad deploy: `git revert` and push.

## Escalate

Immediately if the database is unreachable and RDS shows no failover in progress.
