#!/usr/bin/env bash
# Turns services/*.yaml into the Kubernetes files that Argo CD reads.
# Usage: scripts/render-services.sh           write k8s/staging/services.yaml and k8s/prod/services.yaml
#        scripts/render-services.sh --check   only check that they are up to date (CI does this)
set -euo pipefail
cd "$(dirname "$0")/.."
helm=alpine/helm:3.22.2@sha256:2dba0a1e8a094be67eeb5e816998dcf21d7ca3b717382f85a14263824bcc2cca

new=$(mktemp -d)
trap 'rm -rf "$new"' EXIT
for env in staging prod; do
    {
        echo "# Made by scripts/render-services.sh from services/. Do not edit: change services/ instead."
        docker run --rm --network none -v "$PWD/services:/services:ro" "$helm" \
            template services /services/chart --namespace $env -f /services/services.yaml -f "/services/$env.yaml"
    } >"$new/$env.yaml"
done
for env in staging prod; do
    if [ "${1:-}" = --check ]; then
        diff -u "k8s/$env/services.yaml" "$new/$env.yaml" ||
            { echo "k8s/$env/services.yaml is out of date: run scripts/render-services.sh" >&2; exit 1; }
    else
        cat "$new/$env.yaml" >"k8s/$env/services.yaml"
    fi
done
