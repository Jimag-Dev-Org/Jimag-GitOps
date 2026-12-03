# 1. Kustomize with thin overlays, components and an ApplicationSet

- **Status:** accepted
- **Date:** 2026-09-09

## Context

The repo used base/overlays and felt messy, which raised a fair question: is
Kustomize even the right tool, or do real teams use something else?

Kustomize isn't the problem. It's ArgoCD's first-class integration and is widely
used in production. The problem was a specific anti-pattern: **overlays that
duplicate the base instead of expressing the difference.**

`inventory-svc/overlays/dev/patch-env.yaml` was 59 lines patching a 54-line base.
Roughly 40 of those lines — ports, probes, resources — were verbatim copies. The
genuine difference was about twelve.

That's actively harmful, not just untidy. Change a probe path in `base` and dev
silently keeps the old one, because the fat patch wins.

The image tag had the same disease, appearing in base, the patch, and the
`images:` transformer — three places that could disagree.

## Decision

Kustomize for our applications, Helm for upstream charts. Wrapping someone else's
chart in Kustomize is friction for nothing.

Overlays contain only differences. Every value has exactly one owner — the image
tag lives solely in the overlay's `images:` transformer.

`components/` for cross-cutting opt-in behaviour, so `high-availability` and
`seed-demo` become things an environment includes rather than fragments each
overlay copies. `ApplicationSet` for the two workloads, whose shape genuinely
repeats.

## Rejected

**Helm for our own apps** — scales better across many environments, but Go
templating inside YAML is hard to read and diff, and two apps across two
environments don't need a template language.

**Rendered manifests** — CI renders hydrated YAML into Git, ArgoCD syncs that, so
a PR shows the actual manifest diff. Genuinely excellent at scale. Deferred, not
rejected: a rendering pipeline and a second branch is disproportionate for two
applications. Adopt it when a change ships that nobody could review from the
diff, when there are more than about four environments, or the first time
Kustomize needs conditional logic.

## Consequences

- Overlays get shorter and less self-explanatory. Reading one no longer tells you
  the full spec — `make build` and `kustomize build` are the honest answer.
- A base change now genuinely reaches every environment. That's the point, and
  also the risk: base edits have wider blast radius.
- Components add indirection; you must check the overlay's `components:` list.
- The `images:` transformer matches on image name, so renaming an ECR repository
  without updating it silently stops tag bumps applying.

## Verification

`make validate` renders every overlay and schema-checks it, CRDs included. It
caught two live defects on its first run — the strongest argument that rendering,
not the files, is the source of truth.
