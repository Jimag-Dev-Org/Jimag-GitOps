# 3. Self-hosted Prometheus and Grafana, deployed by ArgoCD

- **Status:** accepted
- **Date:** 2026-09-11

## Context

Two questions, often conflated: *what runs the metrics stack*, and *who deploys
it*.

The platform already has a working `kube-prometheus-stack` configuration,
originally a `helm_release` in Terraform, with ServiceMonitors and
PrometheusRules for `inventory-svc` and SLOs defined in
`inventory-svc/doc/slo-inventory-svc.md`.

## Who deploys it

Terraform knows a Helm release *succeeded*. It does not know whether Prometheus
is scraping, whether Grafana is healthy, or whether someone edited the scrape
config by hand. ArgoCD detects that drift and reverts it.

There is also a mechanical reason. Terraform managing in-cluster resources
requires the `kubernetes` and `helm` providers to be configured from cluster
outputs, which is unreliable when those outputs are created in the same apply —
the trap that previously forced an `enable_argo_bootstrap` toggle and a second
apply. And a `terraform destroy` of the platform layer would take the monitoring
stack with it.

**Decision:** in-cluster observability workloads are ArgoCD Applications.

**This does not mean Terraform has no observability role.** The split is:

| Concern | Owner |
|---|---|
| CloudWatch log groups, retention, KMS | Terraform |
| Alarm topics and notification wiring | Terraform |
| IRSA roles for Fluent Bit, Prometheus, Grafana | Terraform |
| Prometheus, Grafana, Alertmanager, Fluent Bit pods | ArgoCD |
| ServiceMonitors, PrometheusRules, dashboards | ArgoCD |

## What runs it

### Chosen: self-hosted kube-prometheus-stack

Prometheus, Alertmanager, Grafana, node-exporter and kube-state-metrics run
in-cluster. Cost is compute and EBS only.

The deciding factor is **local verification**. The entire testing strategy
depends on running the real manifests in a kind cluster: SLO burn-rate alerts,
the canary AnalysisTemplate and the alert-to-runbook path are all exercised
there. A stack that cannot run locally cannot be tested locally, and the
alternative is discovering that an alert expression is wrong in production.

Cost of this choice: retention, storage sizing, HA and upgrades are ours. A
cluster loss loses metric history.

### Not chosen: Amazon Managed Prometheus + Managed Grafana

AWS operates the metric store and Grafana. No storage or HA to run, IAM-integrated
authentication, retention measured in months, and metrics survive the cluster.
For a team without dedicated platform capacity this is frequently the right
answer, and the operational burden it removes is real.

Rejected because **neither service can run locally**. Prometheus would become a
remote-write agent, and every SLO alert and canary analysis rule would be
unverifiable outside AWS — which removes the property the whole approach is built
on. Secondary: ~$0.30 per 10M samples ingested plus $9/user/month for Grafana,
against a stack that currently costs the price of one EBS volume.

**When it would become right:** metric history mattering more than local
testability, multiple clusters needing one query plane, or a compliance
requirement for retention beyond what self-hosted storage can hold.

### Not chosen (yet): self-hosted with AMP remote-write in production

`kube-prometheus-stack` everywhere as the source of truth, plus `remote_write`
to AMP in production only. Local testing keeps working, and production gains
durable history that outlives the cluster — a genuinely attractive combination,
and the natural next step rather than a rejected alternative.

Deferred only because nothing currently needs metric history to survive a
cluster rebuild, and adding it means an AMP workspace, an IRSA role and a
remote-write configuration that cannot be exercised locally either.

**When to adopt it:** the first time a post-incident review needs metrics from
before a cluster was rebuilt. That is the signal, and it is a configuration
change rather than a migration — which is why deferring costs nothing.

## Consequences

- Metric history does not survive a cluster rebuild. Accepted; recorded in
  `known-gaps.md`.
- Prometheus storage is a 20Gi PVC with 15-day retention and an 8GB size cap.
  Sizing is a guess until real cardinality is observed.
- `serviceMonitorSelectorNilUsesHelmValues: false` and its siblings are
  load-bearing. Left at their default, Prometheus discovers only objects carrying
  the chart's own release label, and anything created by another Application is
  ignored silently. Carried forward from the original working configuration.
- The Grafana admin password comes from External Secrets, not a chart value.
- `kubeControllerManager`, `kubeScheduler`, `kubeEtcd` and `kubeProxy` scrape
  targets are disabled: EKS manages those components and the endpoints do not
  exist, so leaving them enabled produces permanently-failing targets and alerts
  that fire forever.
