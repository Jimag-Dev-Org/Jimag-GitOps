# How this repo is organised

Terraform owns AWS. ArgoCD owns the cluster. Terraform installs ArgoCD and
nothing else inside it — something has to bootstrap ArgoCD and it can't install
itself.

```
projects/    who can deploy what
platform/    third-party add-ons (Helm)
apps/        our workloads (Kustomize)
envs/        what ArgoCD actually reads
```

## projects/

Two AppProjects. `platform` can create CRDs and ClusterRoles; `applications`
can't — the frontend has no business creating a ClusterRole, and ArgoCD will
refuse to sync one. Nothing uses `default`, which permits everything from
everywhere.

## platform/

Upstream charts with a values file each, split `common/` `dev/` `prod/`. Dev
terminates TLS with cert-manager behind ingress-nginx; prod uses an ALB with ACM.
Those aren't variations of one thing, so they don't share a folder.

Helm here rather than Kustomize because these are other people's charts — you
want a chart, a values file and a version pin, which is what Helm is. Our own
manifests are ours, so Kustomize fits better.

The cost: two ingress code paths, and prod's is first exercised in prod. Listed
in known-gaps rather than hidden.

## apps/

```
apps/inventory-svc/
  base/         true everywhere
  components/   opt-in capabilities
  overlays/     what differs per environment
```

Overlays contain **only differences**. The dev overlay is 21 lines. Before this
rework it was 59 against a 54-line base, with ~40 lines copied verbatim — ports,
probes, resources.

That's not just untidy. Change a probe path in `base` and dev silently keeps the
old one, because the fat patch wins. Two sources of truth that look like one, and
you don't find out until something breaks somewhere you thought you'd fixed.

### components/ — the folders that look odd

A Component is a fragment an overlay opts into rather than inherits.

| | dev | prod |
|---|---|---|
| observability | ✅ | ✅ |
| autoscaling | ✅ | ✅ |
| high-availability | — | ✅ |
| seed-demo | ✅ | — |

Without them, "prod spreads across zones, dev doesn't" means either copying the
topology block into prod or putting it in base and patching it out of dev. Both
get worse with each environment. With components the difference is a list you
read, not a diff you compute.

`seed-demo` is the one that earns its keep. `prisma/seed.ts` starts with
`prisma.car.deleteMany()` — it wipes the inventory before inserting three demo
cars. Under ArgoCD with selfHeal, a re-sync in prod would destroy real listings.
It isn't in prod's component list, so it can't run there. Structural, not a
comment someone has to remember.

Cost: reading an overlay no longer tells you the full spec. `make build` renders
it, and `kustomize build` is the only honest answer to "what gets applied?"

## envs/

What Terraform's root Application points at — app-of-apps. Namespaces, secret
stores, the ClusterIssuer (dev only), one Application per add-on, and an
ApplicationSet for the two workloads.

ApplicationSet for apps because they're genuinely identical in shape. Explicit
files for add-ons because they're not — different charts, versions, namespaces,
waves, and three need different IRSA ARNs. Also practical: a Go-templated
ApplicationSet using `range` isn't valid YAML until ArgoCD renders it, so
kubeconform can't check it at all.

## Sync waves

| Wave | |
|---|---|
| -2 | Namespaces, AppProjects |
| -1 | Operators whose CRDs others need — external-secrets, cert-manager, KEDA, Rollouts |
| 0 | ClusterSecretStore, ClusterIssuer, ApplicationSets |
| 1 | ExternalSecrets, ConfigMaps, ServiceAccounts |
| 2 | ingress, monitoring, metrics-server, fluent-bit |
| 3 | Deployments, Services |
| 4 | ScaledObject, ServiceMonitor, PrometheusRule, PDB |
| 5 | Ingress |

Get this wrong and the error misleads you — a ServiceMonitor applied before the
Prometheus CRDs exist fails with "no matches for kind", which reads like a typo.

## A deploy

App CI pushes an image, opens a PR bumping `newTag` in the overlay's
`kustomization.yaml`, ArgoCD syncs. That transformer is the only place an image
tag appears; it used to be in three that could disagree. ECR tags are immutable,
so what's running can't change without a commit. Rollback is `git revert`.

## Scaling

Adding an app is a directory plus one line in each `apps.yaml` generator. Adding
an environment is a copy of `envs/dev` plus an overlay per app — the eight
platform Applications are the real copying cost. Past about six environments that
becomes the thing to fix.

## What we didn't pick

**Helm for our own apps** — better across many environments, but Go templating
inside YAML is hard to diff and two apps across two environments don't need a
template language.

**Rendered manifests** (CI renders hydrated YAML into a branch, ArgoCD syncs
that) — genuinely good, and the PR then shows the real manifest diff. Deferred,
not rejected: it's a rendering pipeline and a second branch for two apps. Adopt
it the first time a change ships that nobody could review from the diff.

**One repo per environment** — strong isolation, but three repos to keep in sync
and every base change becomes three PRs.

**Manifests next to app code** — simpler for developers, but a deploy then needs
an app commit and ArgoCD needs read access to every app repo.

**Git directory generator for add-ons** — would discover them automatically, but
chart, version and namespace vary per add-on, so each folder needs a config file
the generator reads. That's an Application manifest with extra steps.

## Status

Done: structure, manifests, platform Applications, SLO rules and burn-rate
alerts, runbooks, the SLO dashboard, sync waves. The AWS half of observability
(log groups, Fluent Bit IRSA) is done in the infra repo.

Not yet: Argo Rollouts canary, frontend `/metrics`, Karpenter, and the
application changes that let production hold real listings.

More detail in [adr/](adr/) — [0001](adr/0001-manifest-structure.md) manifest
structure, [0002](adr/0002-autoscaling-signals.md) autoscaling,
[0003](adr/0003-observability-stack.md) observability.
