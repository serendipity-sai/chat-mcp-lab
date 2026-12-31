# Kubernetes

[Back to the README](../README.md)

Staging, prod and the monitoring run in one small cluster (k3s), inside Docker on this computer.
Each environment has its own database, passwords and certificates.

| Part | What it does | Version set in |
|---|---|---|
| [Argo CD](https://argo-cd.readthedocs.io) | makes the cluster equal to what is in Git, and undoes changes made by hand | `k8s/argocd/` |
| [Argo Rollouts](https://argoproj.github.io/rollouts) | tries a new version on one copy first | `k8s/rollouts/` |
| metrics-server | measures how busy each pod is, for scaling | `k8s/metrics-server.yaml` |
| Prometheus and Grafana | [monitoring](monitoring.md) | `k8s/monitoring/` |

## Start it

Needs Docker, OpenSSL 3, [k3d](https://k3d.io) and kubectl.

```sh
scripts/k8s-up.sh   # safe to run again
```

This creates the cluster, its secrets and Argo CD, which then downloads the app from GitHub.
Staging is at http://localhost:3100, prod at http://localhost:3200 and Grafana at http://localhost:3300.

```sh
k3d cluster stop chat     # keeps the data
k3d cluster start chat
```

> [!CAUTION]
> `k3d cluster delete chat` deletes the data and passwords of **staging, prod and the monitoring**.
> There are no backups.

The cluster follows this GitHub repository, not your folder. For your own copy, replace `serendipity-sai`
in `k8s/`, `services/` and `tests/`, and run `scripts/render-services.sh`. Your copy also needs a `prod` branch,
and its images on ghcr.io must be public.

## Check it

```sh
tests/k8s.sh          # staging: it works, and what should be blocked is blocked
tests/k8s.sh prod     # the same for prod, but not at the same time: they get in each other's way
tests/monitoring.sh   # every source delivers numbers, and what should be blocked is blocked
tests/scaling.sh      # keeps staging busy for 90 seconds: does it get more copies?
tests/rollout.sh      # releases a broken version in staging: is it refused?
```

While `tests/rollout.sh` runs, some requests in staging fail. That is expected.

## Which branch does what

| Branch | Who changes it | What follows it |
|---|---|---|
| `main` | people, with a pull request | the monitoring |
| `staging` | CI, after every merge to `main` | staging |
| `release` | CI | nothing: it is the proposal for prod |
| `prod` | a person, by merging the release pull request | prod |

Argo CD looks at GitHub every minute. Nothing on the internet needs a way in to this computer.

Each image is built for amd64 (Intel and AMD) and arm64 (Raspberry Pi, newer Macs) under one name,
and each computer downloads the one for its own processor.

### When to run `k8s-up.sh` again

Some files need more rights than Argo CD has. If a pull request changes one of these, run
`scripts/k8s-up.sh` from its branch **before merging**:

- `k8s/namespaces.yaml`
- `k8s/argocd/`, `k8s/argocd-apps.yaml`
- `k8s/rollouts/`, `k8s/metrics-server.yaml`
- files called `*-access.yaml`

A change to `k8s/cluster.yaml` only takes effect in a new cluster.

## Release to prod

After every merge to `main`, CI opens or updates a pull request called "Release ... to prod". Try the version
in staging, then merge it. Argo CD updates prod with the same images as staging.

Within an hour or so, that version gets a name, such as `v0.1.1`: on the images, as a Git tag, and on the
[Releases](https://github.com/serendipity-sai/chat-mcp-lab/releases) page with a list of what changed. To get
it right away, press "Run workflow" on the
[Release](https://github.com/serendipity-sai/chat-mcp-lab/actions/workflows/release.yml) page.

| Label | On | Effect |
|---|---|---|
| `enhancement`, `security`, `bug`, `documentation` | each normal pull request | the heading it gets in the list |
| none | the release pull request | `v0.1.1` becomes `v0.1.2` |
| `minor` | the release pull request | a new feature: `v0.1.1` becomes `v0.2.0` |
| `major` | the release pull request | a big change: `v0.1.1` becomes `v1.0.0` |

The cluster itself keeps using the commit hash, because a name can be moved to another image.

**To go back**, press "Revert" on the release pull request and merge the result. This does not undo
changes to the data.

## Find a problem

Start with the [dashboard](monitoring.md). Then:

```sh
kubectl --context k3d-chat -n argocd get applications          # does it match GitHub, is it healthy?
kubectl --context k3d-chat -n staging get pods
kubectl --context k3d-chat -n staging logs deploy/write-service
kubectl --context k3d-chat -n staging describe pod NAME        # why does it not start?
kubectl --context k3d-chat -n staging describe rollout read-service   # why was a version refused?
```

Changes made with `kubectl` are undone within a minute or so. To keep one, make a pull request.

Argo CD also has a web page. Log in as `admin`:

```sh
kubectl --context k3d-chat -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
kubectl --context k3d-chat -n argocd port-forward svc/argocd-server 8080:80   # then open http://localhost:8080
```
