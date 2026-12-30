#!/usr/bin/env bash
# Creates the cluster if needed, and Argo CD, which then runs the app from GitHub.
# Safe to run again. To change the app, merge to main: Argo CD undoes changes made by hand.
set -euo pipefail
cd "$(dirname "$0")/.."
k() { kubectl --context k3d-chat "$@"; }

k3d cluster get chat >/dev/null 2>&1 || k3d cluster create --config k8s/cluster.yaml
k apply -f k8s/namespaces.yaml
scripts/k8s-secrets.sh staging
scripts/k8s-secrets.sh prod
scripts/k8s-secrets.sh monitoring
k apply -f k8s/monitoring-access.yaml
k apply -f k8s/metrics-server.yaml
k -n kube-system rollout status deployment/metrics-server --timeout 180s
k apply --server-side -k k8s/rollouts
k -n argo-rollouts rollout status deployment/argo-rollouts --timeout 180s

k apply --server-side -k k8s/argocd
k apply -f k8s/argocd-access.yaml
for part in deployment/argocd-redis deployment/argocd-repo-server deployment/argocd-server \
    statefulset/argocd-application-controller; do
    k -n argocd rollout status $part --timeout 180s
done
k apply -f k8s/argocd-apps.yaml
k -n argocd wait application/staging --for=jsonpath='{.status.sync.status}'=Synced --timeout 180s
k -n argocd wait application/staging --for=jsonpath='{.status.health.status}'=Healthy --timeout 180s
for env in staging prod; do
    k -n $env get pod db-0 >/dev/null 2>&1 || continue
    k -n $env wait pod/db-0 --for=condition=Ready --timeout 120s
    scripts/k8s-db-monitor.sh $env
done
k -n argocd wait application/monitoring --for=jsonpath='{.status.health.status}'=Healthy --timeout 300s
echo "staging: http://localhost:3100"
echo "prod:    http://localhost:3200 (after the first release is merged)"
echo "Grafana: http://localhost:3300"
