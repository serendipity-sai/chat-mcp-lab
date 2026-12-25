#!/usr/bin/env bash
# Builds the app and runs it in staging, creating the cluster if needed. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."
k() { kubectl --context k3d-chat "$@"; }
repo=ghcr.io/serendipity-sai

k3d cluster get chat >/dev/null 2>&1 || k3d cluster create --config k8s/cluster.yaml
docker build -q -t $repo/chat-backend:local backend
docker build -q -t $repo/chat-mcp-server:local mcp-server
docker build -q -t $repo/chat-ui:local ui
docker build -q -t $repo/chat-agent:local agent
k3d image import -c chat $repo/chat-{backend,mcp-server,ui,agent}:local

k apply -f k8s/namespaces.yaml
scripts/k8s-secrets.sh staging
k apply -k k8s/staging
k -n staging rollout restart deployment # the tag is always "local", so ask for the new images
k -n staging rollout status statefulset/db --timeout 180s
for d in user-service read-service write-service mcp-server ui; do
    k -n staging rollout status deployment/$d --timeout 120s
done
echo "staging: http://localhost:3100"
