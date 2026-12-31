# Security

[Back to the README](../README.md)

The idea everywhere: each part can do only what it needs, so a mistake or a break-in in one part stays there.
Why the LLM cannot write is explained in the [README](../README.md#why-the-llm-cannot-write).

## In the cluster

| Lock | Where |
|---|---|
| Ports open on this computer only | `k8s/cluster.yaml` |
| No root, no extra privileges, read-only files | `k8s/namespaces.yaml`, `services/chart`, `k8s/base/lockdown.yaml` (database) |
| All traffic blocked except the listed paths; no internet | `k8s/base/network-policies.yaml`, `calls` in `services/services.yaml` |
| Each program gets only the secrets it needs | `scripts/k8s-secrets.sh` |
| Argo CD deploys this repo only, and cannot read the secrets | `k8s/argocd-access.yaml`, `k8s/argocd-apps.yaml` |
| Limits on memory, CPU and disk | `k8s/base/limits.yaml` |
| Argo Rollouts changes staging and prod only, and cannot read the app's secrets | `k8s/rollouts/access.yaml` |
| Monitoring is read-only: no secrets, no messages, no internet | `k8s/monitoring-access.yaml`, `k8s/monitoring/network-policies.yaml` |
| Secrets are never in Git, and are encrypted on disk | `scripts/k8s-secrets.sh`, `k8s/cluster.yaml` |

`tests/k8s.sh` and `tests/monitoring.sh` try to break these rules, and fail if one of them gives way.

## With Docker Compose: who can reach what

| Network | Members |
|---|---|
| `data` (internal) | db, user-service, write-service, read-service |
| `web` (internal) | ui, user-service, write-service, read-service |
| `tools` (internal) | mcp-server, read-service |
| `ui-edge` | ui (publishes port 3000 on localhost) |
| `mcp-edge` | mcp-server (publishes port 8000 on localhost), agent |

Postgres is only on `data` and publishes no port. Check it from the MCP container:

```sh
docker compose exec mcp-server python -c "import socket; socket.create_connection(('db', 5432), 3)"
# fails: the name "db" does not exist on its networks
docker compose exec mcp-server python -c "import socket; socket.create_connection(('read-service', 8080), 3)"
# no output: it connected
```

## What is encrypted

| Connection | Protection |
|---|---|
| Claude Code or agent -> MCP server | HTTPS (post-quantum if the client supports it) and a secret token |
| Rust services -> Postgres | TLS 1.3 with post-quantum key exchange only (X25519MLKEM768); the services check the certificate, and Postgres refuses unencrypted logins |
| nginx or MCP server -> Rust services | plain HTTP, only inside Docker or the cluster |
| Browser -> UI | plain HTTP, only on localhost |

The certificates last 825 days. To replace them in the Docker Compose version, delete `certs/`, run `scripts/setup-secrets.sh`,
then `docker compose up -d --force-recreate`. To change a database password, edit `.env`, then
`docker compose up -d db && scripts/apply-db-passwords.sh && docker compose up -d`.

In the cluster, staging and prod each have their own certificates, also for 825 days. There is no script to
replace those yet.

## On GitHub

- `main` and `prod` only change through a pull request.
- CI scans the whole history for secrets.
- CI has read-only rights, except in the jobs that publish images, branches and releases.

## What is not protected

The web page has no login. That is why every port is open on this computer only. Do not open it to other
people before it has one.
