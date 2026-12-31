# Services

[Back to the README](../README.md)

Every service is described in one file, `services/services.yaml`. A Helm template (`services/chart`) turns
that into the Kubernetes files, with the same security settings for each service.

## Change or add a service

`services/services.yaml` says what each service needs. The explanation of every setting is at the top of that file.

```yaml
  search-service:
    image: chat-backend
    port: 8080
    health: /health
    database: read
    env: { SERVICE: search }
```

If another service should reach it, add its name to that one's `calls`. Then run:

```sh
scripts/render-services.sh   # writes k8s/staging/services.yaml and k8s/prod/services.yaml
tests/services.sh            # mistakes are refused, everything is locked down
```

Commit both the change and the generated files: the pull request then shows exactly what will change in
the cluster. CI refuses generated files that are out of date. What is different per environment goes in
`services/staging.yaml` or `services/prod.yaml`.

A new image also has to be added to the build (`.github/workflows/ci.yml`, `scripts/join-images.sh`,
`scripts/release.sh`) and to `images` in `k8s/*/kustomization.yaml`, and a new secret to `scripts/k8s-secrets.sh`.

## More copies when busy

```yaml
    scale: { min: 1, max: 3 }
```

metrics-server measures how busy each pod is. If the average passes 70% of the processor time a copy
asks for, Kubernetes starts more copies. After about 5 quiet minutes it stops them again. In prod, `ui`
and `read-service` always have at least 2, so one can stop without an outage. They all run on this one
computer, so this does not help if the computer itself stops.

Use it only for services that remember nothing between requests. `mcp-server` remembers its sessions
and the database its data, so they have one copy. Each copy of a Rust service opens up to 5 database
connections, and Postgres allows 100.

## Try a new version on one copy first

```yaml
    rollout: { check: /stats }
```

[Argo Rollouts](https://argoproj.github.io/rollouts) starts one copy of a new version next to the old ones. For about
2 minutes it asks that copy for the `check` page, and Prometheus counts the errors that real users get
from it. If both are fine, the rest follows. If not, the new copy stops, the old version stays, and the
dashboard shows "New version refused". `read-service` works this way.

While a version is being tried, it gets about a third of the requests in prod and half in staging. If it
is broken, those requests fail until it is refused. Changes to the database are not undone.

To go on after a refusal, merge a fix (or, for prod, revert the release). If the version was fine and
something else was wrong, try it again:

```sh
kubectl --context k3d-chat -n staging patch rollout read-service --subresource status --type merge -p '{"status":{"abort":false}}'
```
