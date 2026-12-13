# How ArgoCD authenticates to this repository

## Right now: it doesn't need to

`Jimag-GitOps` is public, so ArgoCD reads it anonymously. There's no repository
Secret in the cluster and no token in Terraform.

**That's an exception, not the pattern.** These repos are public so the work can
be read by anyone reviewing it. In a real organisation they'd all be private, and
the rest of this file is what you'd actually do.

## Options

| Method | Lifetime | Tied to a person | Verdict |
|---|---|---|---|
| GitHub App | ~1h, auto-refreshed | no | use this |
| Deploy key | until rotated | no | fine for one repo |
| Fine-grained PAT | until expiry | **yes** | last resort |
| Classic PAT | until revoked | **yes** | never |

"Tied to a person" is the column that matters. A PAT belongs to a human account —
when they leave or the token gets revoked by org policy, deployment stops, and it
surfaces as an unrelated sync error at the worst moment.

## GitHub App (recommended)

ArgoCD exchanges the App's private key for a short-lived installation token
itself, so the long-lived material lives in Secrets Manager and never in Git.

Create the App with **Contents: Read-only**, install it on this repo only, note
the App ID and Installation ID, generate a private key. Then:

```bash
aws secretsmanager create-secret \
  --name /jimag/platform/argocd/github-app \
  --secret-string "$(jq -n --arg id "$APP_ID" --arg inst "$INSTALL_ID" \
      --arg key "$(cat private-key.pem)" \
      '{appID:$id, installationID:$inst, privateKey:$key}')"
```

ArgoCD picks up any Secret in its namespace labelled
`argocd.argoproj.io/secret-type: repository`, so External Secrets delivers it:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: argocd-repo-jimag-gitops
  namespace: argocd
  annotations:
    argocd.argoproj.io/sync-wave: "1"
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-secretsmanager
    kind: ClusterSecretStore
  target:
    name: argocd-repo-jimag-gitops
    template:
      engineVersion: v2
      metadata:
        labels:
          argocd.argoproj.io/secret-type: repository
      data:
        type: git
        url: https://github.com/Jimag-Dev-Org/Jimag-GitOps.git
        githubAppID: "{{ .appID }}"
        githubAppInstallationID: "{{ .installationID }}"
        githubAppPrivateKey: "{{ .privateKey }}"
  data:
    - secretKey: appID
      remoteRef: { key: /jimag/platform/argocd/github-app, property: appID }
    - secretKey: installationID
      remoteRef: { key: /jimag/platform/argocd/github-app, property: installationID }
    - secretKey: privateKey
      remoteRef: { key: /jimag/platform/argocd/github-app, property: privateKey }
```

Grant the ESO IRSA role read on that secret ARN. The sync wave matters — this has
to land before any Application tries to pull.

A deploy key is the same shape with `sshPrivateKey` and an `ssh://` URL. Simpler,
fine for one repo, manual rotation.

## What must never happen

The earlier design had this:

```hcl
variable "argocd_gitops_pat" {
  sensitive = true
  default   = "git"
}
```

`sensitive = true` hides a value from CLI output. It does **not** encrypt state —
the token sat in plaintext in the state file and the state bucket. And a
credential variable with a default fails open: a missing token produces a broken
Secret instead of a loud error.

ADR 0001 in the infra repo now denies `secretsmanager:GetSecretValue` to every CI
role, so this class of mistake fails at apply.

## Order of operations when going private

1. Create the App, store the key.
2. Commit the ExternalSecret.
3. `kubectl -n argocd get secret argocd-repo-jimag-gitops` — confirm it exists.
4. Confirm ArgoCD shows the repo connected under Settings → Repositories.
5. *Then* flip the repo to private.

Flipping first means every Application goes Unknown, and ArgoCD's error for a
missing credential on a now-404 repo looks a lot like a deleted repo.

Rotation: `refreshInterval: 1h` picks up a new value within the hour. To force it:

```bash
kubectl -n argocd annotate externalsecret argocd-repo-jimag-gitops \
  force-sync=$(date +%s) --overwrite
```
