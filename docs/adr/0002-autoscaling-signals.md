# 2. Autoscale on requests per second, with KEDA

- **Status:** accepted
- **Date:** 2026-09-09
- **Thresholds:** measured 2026-09-13, see below

## Context

One HPA existed, on `inventory-svc`, scaling on CPU at 70%. The frontend had none.

An unscaled frontend in front of an autoscaled API just moves the bottleneck, so
both need one.

The original reasoning for preferring RPS was that `inventory-svc` is I/O bound —
it awaits Prisma and S3, so latency should degrade before CPU does. **Measurement
disproved that**, and the corrected version is below.

## Decision

RPS per pod is the primary signal for both services, CPU 80% as a floor. KEDA
takes the highest replica count any trigger asks for, so CPU can only push
replicas up, never hold them down.

Scaling is deliberately asymmetric — `scaleUp` stabilises over 30s, `scaleDown`
over 300s. Scaling up late costs latency; scaling down early costs a thrash
cycle. More teams get burned by default stabilisation windows than by picking the
wrong metric.

### "Why not just use HPA?"

We do. KEDA doesn't replace the HPA — it writes one. A `ScaledObject` creates a
`HorizontalPodAutoscaler` named `keda-hpa-<name>`, and KEDA runs the metrics
adapter that HPA queries. The CPU trigger is passed straight through as a normal
resource metric.

So the real question is how the HPA gets a request-rate metric, and there are
three answers:

| | Scales on | Extra component |
|---|---|---|
| Plain HPA | CPU, memory only | none |
| HPA + Prometheus Adapter | any Prometheus metric | Prometheus Adapter |
| HPA + KEDA | Prometheus + 60 other sources | KEDA operator |

Plain HPA is out on signal, not on tooling: it can only read what the metrics
API exposes natively, and RPS is the signal we have an SLO on.

That leaves two ways to get Prometheus metrics into an HPA, and both are an extra
component — so "KEDA adds a dependency" isn't a point in the adapter's favour.
KEDA was chosen because it costs about the same and covers the next problem too:
scale-to-zero, and SQS or Kafka triggers if async work appears. Prometheus
Adapter solves exactly this problem and no future one.

The honest cost: KEDA is an operator plus CRDs where the adapter is a single
deployment, and `ScaledObject` is one more concept between the manifest and the
HPA it produces.

Rejected: memory. Node's heap doesn't return to the OS, so it ratchets up and
never scales back down.

## What the measurements actually showed

One pod, the real image, 5000 rows, `hey` against `GET /api/cars?pageSize=20`.

Concurrency sweep at 1 CPU:

| conc | rps | p50 | p95 |
|---|---|---|---|
| 1 | 121 | 7ms | 12ms |
| 2 | 183 | 9ms | 19ms |
| 5 | 140 | 21ms | 74ms |
| 10 | 127 | 82ms | 180ms |
| 15 | 120 | 106ms | 231ms |
| 20 | 120 | 161ms | **292ms** |
| 30 | 99 | 258ms | 482ms |

Throughput plateaus from concurrency 5 while latency climbs linearly — queuing,
not headroom. p95 crosses the 300ms SLO between 20 and 30 concurrent requests.

**First hypothesis: the Prisma connection pool.** Wrong. Raising
`connection_limit` from 5 to 20 changed nothing (88 → 96 → 91 rps, inside noise).

**Actual cause: CPU.** Under load the container sat at **104% of its 1 CPU** while
Postgres used 30–55%. Node is single-threaded and the work is Prisma
deserialisation plus serialising 3.4KB JSON responses — that is CPU, not I/O.
Capacity scales almost linearly with it:

| CPU | rps | p95 |
|---|---|---|
| 0.5 | 33 | 796ms |
| 1.0 | 86 | 318ms |
| 2.0 | 176 | 150ms |

**So the original justification was wrong.** CPU is a perfectly valid signal for
this service. RPS remains the primary for a different and better reason: it is
the quantity the SLO is written against, so the scaling trigger and the error
budget are measured in the same units. CPU stays as a floor.

### The numbers, and where each comes from

| Setting | Value | Derivation |
|---|---|---|
| `requests.cpu` | `1` | 1 CPU is what p95 ≤ 300ms costs at ~100 rps |
| `requests.memory` | `128Mi` | measured 63MiB under load |
| RPS threshold | `70` | 70% of the ~100 rps SLO-compliant capacity |
| CPU floor | `80%` | at 70 rps a pod uses ~700m of 1000m, so 80% fires only when CPU rises without traffic |

### The bug the measurement caught

The CPU request was `100m` while actual usage under load is ~1000m. HPA computes
utilisation against the **request**, so that reads as 1000% — and a CPU trigger
at 80% would have been permanently exceeded, pinning replicas to the maximum
regardless of traffic. The autoscaler would have looked like it was working.

### Caveats

Measured on a laptop against containerised Postgres on the same host, so absolute
numbers will differ in EKS — network latency to RDS is real, and node CPU differs
from a MacBook core. The *shape* is what transfers: CPU-bound, linear in CPU,
p95 crossing 300ms around 100 rps per CPU. Re-measure in the kind cluster during
Phase 5 and again after the first real deploy.

## maxReplicaCount is a database constraint, not a capacity one

This is the part that matters.

```
maxReplicas ≤ (max_connections − reserved − migration job) ÷ connection_limit ÷ canary surge
```

`db.t3.micro` allows roughly 112 connections. Prisma's default pool is
`num_physical_cpus * 2 + 1`, and **inside a container Prisma reads the host
node's CPU count, not the pod's limit** — on a 4-vCPU node that's 9 per pod,
silently.

15 pods × 9 = 135 against a ~112 ceiling. Traffic rises, the autoscaler adds
pods, the pool is exhausted, and *every* pod starts failing — including the ones
that were fine. The mechanism meant to absorb a spike converts it into an outage.

So: `connection_limit=5` is pinned in the `DATABASE_URL` template, and the cap is
derived from it. Do not raise `maxReplicaCount` without redoing this arithmetic.

## Consequences

- KEDA owns the underlying HPA. Do not also commit an `HorizontalPodAutoscaler`
  for the same target.
- The HPA targets the `Rollout`, not the Deployment, with `ignoreDifferences` on
  `/spec/replicas` or ArgoCD fights the autoscaler forever.
- Frontend runs CPU-only until `/metrics` ships — Next.js 14.2 middleware is
  Edge-runtime, so `prom-client` can't run there.
- Scaling now depends on Prometheus. If it's down KEDA holds the last count; the
  CPU trigger keeps working, which is a second reason to keep it.
