# Monitoring

[Back to the README](../README.md)

```
Rust services, db-exporter, kube-state-metrics, node-exporter, kubelet, Argo CD, Argo Rollouts
        ^
        | every 30 s
   Prometheus (keeps 30 days, at most 4 GB)  <--  Grafana (http://localhost:3300)
```

## Open the dashboard

Log in to Grafana as `admin`. This prints the password:

```sh
kubectl --context k3d-chat -n monitoring get secret grafana-admin -o jsonpath='{.data.password}' | base64 -d; echo
```

To open it from a phone, [Tailscale](https://tailscale.com) can pass it on to your own devices only, over HTTPS:

```sh
sudo tailscale serve --bg http://127.0.0.1:3300   # undo: sudo tailscale serve reset
```

Never use `tailscale funnel` for this: that one opens it to the whole internet.

## What it warns about

The dashboard shows these under "Problems". It does not send messages to a phone.

| About | Problems |
|---|---|
| The app | Pod not ready, Service has no running copy, Keeps restarting, Memory almost at its limit, Requests are failing |
| Releases | New version refused, Differs from GitHub |
| The database | Database unreachable |
| The computer | Disk almost full, Computer low on memory, Processor too hot |
| The monitoring itself | No numbers coming in |

## Change it

The dashboard is `k8s/monitoring/dashboards/overview.json` and the problems it looks for are in
`k8s/monitoring/alerts.yml`. Argo CD runs both from `main`, so change them with a pull request. They do not
go through staging first. This tests the rules:

```sh
docker run --rm --entrypoint promtool -v "$PWD:/repo:ro" quay.io/prometheus/prometheus:v3.17.0 test rules /repo/tests/alerts.yml
```
