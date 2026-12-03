# Jimag-GitOps

ArgoCD Applications and Kustomize overlays for the Jimag Autos marketplace.

Paired with [Jimag-Infrastructure](https://github.com/Jimag-Dev-Org/Jimag-Infrastructure).
The boundary between them:

> **Terraform owns AWS. ArgoCD owns the cluster.**
>
> Terraform provisions AWS resources and installs ArgoCD. *Everything* that runs
> on the cluster is defined here — platform add-ons and applications alike.

If something is a `helm_release` in the Terraform repo, it belongs here.

## Layout

```
bootstrap/     app-of-apps entry point per environment
projects/      AppProjects — no Application uses `default`
platform/      add-ons: ingress, secrets, observability, delivery
apps/          frontend, inventory-svc — base + per-env overlays
envs/          per-environment Applications
docs/          decisions, runbooks, deployment strategy
tests/local/   kind harness: the real manifests, on a laptop
```

## Getting started

```bash
make validate   # render every overlay, schema-check it — no cluster needed
make overlays   # list what will be rendered
make build      # write rendered output to build/ for inspection
```

`make validate` is the gate. It renders with Kustomize and checks the result
against the real Kubernetes API schema, including CRDs — so a manifest the API
server would reject fails here first, on your laptop, instead of as a sync error.

## How a change reaches the cluster

```
app repo CI                    this repo                     cluster
─────────────────────────────────────────────────────────────────────
build + push image  ──▶  PR bumps newTag in the      ──▶  ArgoCD syncs
to ECR                   overlay kustomization             the change
                         (single owner of the tag)
```

The `images:` transformer in each overlay's `kustomization.yaml` is the **only**
place an image tag is set. Nothing else should carry one.

## Where to read next

| If you want to know | Read |
|---|---|
| **How this repo is organised, and why** | [docs/repository-structure.md](docs/repository-structure.md) |
| Why the manifests are structured this way | [ADR 0001 — manifest structure](docs/adr/0001-manifest-structure.md) |
| What we autoscale on, and how the numbers were derived | [ADR 0002 — autoscaling signals](docs/adr/0002-autoscaling-signals.md) |
| Why Prometheus runs in-cluster rather than AMP | [ADR 0003 — observability stack](docs/adr/0003-observability-stack.md) |
| What to do when an alert fires | [docs/runbooks/](docs/runbooks/) |
| How ArgoCD authenticates here — and what changes when the repo is private | [docs/argocd-repository-access.md](docs/argocd-repository-access.md) |
| Every decision, indexed | [docs/adr/](docs/adr/) |

| How a version ships, and how it rolls back | [docs/deployment-strategy.md](docs/deployment-strategy.md) |

Still to be written: `docs/local-testing.md` (the kind harness) and
`docs/adding-an-application.md`.

## Conventions that are not obvious

- **No secret value ever appears in this repository, in any form** — base64
  included. Base64 is encoding, not encryption. Credentials arrive through
  External Secrets from AWS Secrets Manager.
- **Sync waves are explicit.** Anything with a dependency carries
  `argocd.argoproj.io/sync-wave`.
- **Database migrations are a PreSync hook, never a plain Job.** A `Job` with a
  fixed name cannot be re-synced — its pod template is immutable, so the second
  sync fails with a field-immutable error.
- **Dev and prod ingress differ deliberately.** Dev uses ingress-nginx with
  cert-manager; prod uses the AWS Load Balancer Controller with ACM. The
  trade-off is recorded in the ADRs.
