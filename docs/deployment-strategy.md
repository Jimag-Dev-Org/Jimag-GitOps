# How a version ships, and how it comes back

## The path

```
app repo CI          this repo                  cluster
─────────────────────────────────────────────────────────────
build, push    ──▶   PR bumps newTag in   ──▶   ArgoCD syncs
dev-<sha>            overlays/<env>/            Rollout starts
to ECR               kustomization.yaml
```

The `images:` transformer is the only place a tag appears. ECR tags are
immutable, so what's running cannot change without a commit.

## The canary

```
setWeight 20  →  pause 2m  →  analysis
setWeight 50  →  pause 2m  →  analysis
setWeight 100 →  promoted
```

Analysis runs against Prometheus: 5xx ratio ≤ 1%, p95 ≤ 500ms, five samples a
minute apart, tolerating two bad ones. A failure aborts and shifts everything
back to stable without anyone being paged.

`consecutiveErrorLimit: 1` matters more than it looks. A query returning *no
data* is an error, not a pass — otherwise a canary receiving zero traffic sails
through every check and gets promoted on no evidence.

**dev** runs this without `trafficRouting`, so weight is approximated by replica
count. The steps, the analysis, the abort and the promotion behave identically;
only the traffic split differs. **prod** adds `trafficRouting.alb`, which shifts
real ALB target-group weight — the one part that cannot be exercised outside AWS.

## Watching it

```bash
kubectl argo rollouts get rollout frontend -n dev --watch
kubectl argo rollouts status frontend -n dev
```

Both versions are addressable during the rollout:

```bash
kubectl -n dev port-forward svc/frontend-stable 8080:80   # old
kubectl -n dev port-forward svc/frontend-canary 8081:80   # new
```

## Rolling back

Four options, fastest first.

**Mid-rollout — instant, no pull.**
```bash
kubectl argo rollouts abort frontend -n dev
```
Traffic returns to stable immediately. The canary ReplicaSet is scaled to zero.

**Within 10 minutes of promotion — instant, no pull.**
```bash
kubectl argo rollouts undo frontend -n dev
```
`scaleDownDelaySeconds: 600` keeps the previous ReplicaSet's pods running, so
this is a selector change rather than a deploy.

**Up to 5 revisions back — needs an image pull.**
```bash
kubectl argo rollouts undo frontend -n dev --to-revision=3
```
`revisionHistoryLimit: 5` retains the specs; the pods are recreated.

**The GitOps way — slowest, and the only one that survives.**
```bash
git revert <sha> && git push
```
The three above leave the cluster disagreeing with Git, and ArgoCD's `selfHeal`
will eventually put the bad version back. Use them to stop the bleeding, then
revert.

## What retains the old version

| | Retention | Rollback cost |
|---|---|---|
| Canary + stable Services | during rollout | instant |
| Previous ReplicaSet, warm | 10 min after promotion | instant |
| ReplicaSet specs | 5 revisions | one image pull |
| ECR images, immutable tags | 50 images | one image pull |

The ECR lifecycle policy refuses fewer than 10 retained images, because an
expired image is a rollback target you no longer have.

## Why not blue/green

Blue/green needs full duplicate capacity for the whole cutover and gives a binary
switch — either nobody sees the new version or everybody does. Canary exposes it
to 20% first, which is how the analysis gets evidence before full promotion.

Blue/green is the better choice when a version cannot run alongside its
predecessor — an incompatible schema migration, for instance. That is worth
revisiting if migrations ever stop being backward-compatible.

## Migrations

Schema migrations run as an ArgoCD **PreSync hook** before any new pod starts, in
every environment. They must therefore be backward-compatible: during a canary,
old and new pods share one database.

Demo listings are a separate, **dev-only** hook. `prisma/seed.ts` begins with
`prisma.car.deleteMany()`, so in production it would destroy real inventory on
any re-sync.
