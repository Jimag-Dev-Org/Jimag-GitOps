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
build, scan, sign   ──▶  PR pins the image digest    ──▶  ArgoCD syncs
push to ECR              in the overlay kustomization      the change
                         (dev auto-merges, prod needs
                          an approving review)
```

The `images:` transformer in each overlay's `kustomization.yaml` is the **only**
place an image is set, always by digest. Nothing else should carry one.

## Repository access

Two identities touch this repo, each with the least access its job needs:

| Who | Access | How |
| --- | --- | --- |
| App pipelines (inventory-svc, frontend) | Write: open and merge deploy PRs | GitHub App `jimag-gitops-bot`, installed on this repo only. Each run gets a token valid for one hour. |
| ArgoCD | Read | None needed while the repo is public. |

No personal access tokens are used. They act as a person, usually reach every
repo that person can, and outlive whoever created them.

**If this repo becomes private**, ArgoCD needs read credentials:

1. Create a second GitHub App, `jimag-argocd-reader`, with *Contents: Read-only*,
   installed on this repo only. It is separate from the writer app, so a leaked
   ArgoCD key can read manifests but never change what is deployed.
2. Store its private key in AWS Secrets Manager.
3. External Secrets syncs it into the `argocd` namespace as a repository
   credentials Secret (label `argocd.argoproj.io/secret-type: repo-creds`)
   holding `githubAppID`, `githubAppInstallationID` and `githubAppPrivateKey`.
   ArgoCD picks it up automatically.

The key never passes through Terraform state (ADR 0002), and the connection is
declared in git rather than added by hand in the ArgoCD UI.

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
