# InventorySvcPodRestarting

More than two restarts in 15 minutes. Users may not notice yet — this is usually
an early warning.

## Check

```bash
kubectl -n dev get pods -l app=inventory-svc -o wide
kubectl -n dev logs <pod> --previous --tail=50
kubectl -n dev describe pod <pod> | grep -A5 'Last State'
```

`Reason: OOMKilled` means the memory limit. The service is limited to 512Mi;
Node's heap grows under load and Prisma holds connection buffers.

`Reason: Error` with a liveness probe failure means the app stopped responding
without exiting — usually event-loop blocking.

## Mitigate

OOM: raise `resources.limits.memory` in `apps/inventory-svc/base/deployment.yaml`.
Raise the request too, or the scheduler will keep placing it on a full node.

Liveness flapping: check whether the probe timeout (2s) is too tight under load
before assuming the app is broken. A slow database makes a healthy app look dead.

## Escalate

If restarts continue after a limit increase, it's a leak rather than sizing.
Capture a heap snapshot before restarting again.
