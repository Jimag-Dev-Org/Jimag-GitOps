# Architecture decision records

One file per decision that was not obvious — the context, the options weighed,
what was chosen, and what it costs. Written so a reader can tell a deliberate
trade-off from an accident.

| # | Decision | Status | Date |
|---|---|---|---|
| [0001](0001-manifest-structure.md) | Kustomize with thin overlays, components and an ApplicationSet | accepted | 2026-09-09 |
| [0002](0002-autoscaling-signals.md) | Autoscale on requests per second, with KEDA | accepted | 2026-09-09 |
| [0003](0003-observability-stack.md) | Self-hosted Prometheus and Grafana, deployed by ArgoCD | accepted | 2026-09-11 |

Infrastructure decisions live in the paired repository, at
[Jimag-Infrastructure/docs/adr/](https://github.com/Jimag-Dev-Org/Jimag-Infrastructure/tree/main/docs/adr).
