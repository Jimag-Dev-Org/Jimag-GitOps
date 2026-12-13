# InventorySvcAvailabilityBudgetBurnFast

**Users are getting 5xx on car listings right now.** At this rate 2% of the
30-day error budget goes every hour.

Fires when both the 1h and 5m error ratios exceed 1.44%. Both windows must be
burning, so this isn't a blip that already resolved.

## Confirm

```bash
kubectl -n dev get pods -l app=inventory-svc
kubectl -n dev logs -l app=inventory-svc --tail=100 | grep -i error
```

Grafana → Inventory SLO → error budget remaining. If it's above 90% and falling
slowly, this is probably a short spike and the moderate-burn alert is the better
signal.

## Check, in order

1. **Recent deploy?** `kubectl argo rollouts get rollout frontend -n dev`, and
   check the last merged PR in Jimag-GitOps. Most 5xx spikes are the last change.
2. **Database.** `kubectl -n dev exec deploy/inventory-svc -- npx prisma db execute --stdin <<< 'SELECT 1'`
   A failing readiness probe with a healthy liveness probe means the DB, not the app.
3. **Connection pool.** Replicas × 5 approaching `max_connections` produces 5xx
   on *every* pod. See [InventorySvcDatabaseConnectionsHigh](InventorySvcDatabaseConnectionsHigh.md).
4. **Logs in CloudWatch.** Log group `/aws/eks/jimag-<env>/workloads`:
   ```
   fields @timestamp, statusCode, route, msg
   | filter statusCode >= 500
   | stats count() by route, msg
   ```

## Mitigate

Deploy-related — roll back:
```bash
kubectl argo rollouts abort inventory-svc -n dev     # if mid-rollout
git revert <sha> && git push                          # if already promoted
```

Database-related: check RDS console for failover or storage-full, and see
`Jimag-Infrastructure/docs/dr/strategy.md` if the instance is unreachable.

## Escalate

If not mitigated in 30 minutes, or the error budget drops below 50%, treat it as
an incident and pause further deploys to inventory-svc per the error-budget
policy in `inventory-svc/doc/slo-inventory-svc.md`.
