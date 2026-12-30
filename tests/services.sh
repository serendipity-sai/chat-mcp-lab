#!/usr/bin/env bash
# Tests the service template: mistakes in services.yaml are refused, and every workload is locked down.
# Needs only Docker and kubectl, not the cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
helm=$(sed -n 's/^helm=//p' scripts/render-services.sh)
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
render() { docker run --rm -i --network none -v "$PWD/services:/services:ro" "$helm" \
    template services /services/chart -f /services/services.yaml -f - 2>&1; }

refused() { # refused NUMBER DESCRIPTION EXPECTED_MESSAGE YAML
    local out
    if out=$(render <<<"$4"); then echo "FAIL  $2: accepted"
    elif grep -qi -- "$3" <<<"$out"; then echo "ok    $2"
    else echo "FAIL  $2: refused, but for another reason: $out"; fi >"$dir/$1"
}
refused 1 "a misspelled setting is refused" "metricPort" 'services: { x1: { image: a, port: 80, metricPort: 1 } }' &
refused 2 "a call to a service that does not exist is refused" "does not exist" 'services: { x1: { image: a, port: 80, calls: [nobody] } }' &
refused 3 "running as root is refused" "user" 'services: { x1: { image: a, port: 80, user: 0 } }' &
refused 4 "a service without a port is refused" "port" 'services: { x1: { image: a } }' &
refused 5 "an unknown database login is refused" "database" 'services: { x1: { image: a, port: 80, database: admin } }' &
refused 6 "too many copies are refused" "replicas" 'services: { x1: { image: a, port: 80, replicas: 50 } }' &
refused 7 "a service named like the database is refused" "both a service and a database" 'services: { db: { image: a, port: 80 } }' &
refused 8 "scaling to too many copies is refused" "scale" 'services: { x1: { image: a, port: 80, scale: { min: 1, max: 50 } } }' &
refused 9 "scaling from more to fewer is refused" "more than scale.max" 'services: { x1: { image: a, port: 80, scale: { min: 3, max: 2 } } }' &
refused 10 "both a fixed number and scaling is refused" "both replicas and scale" 'services: { x1: { image: a, port: 80, replicas: 2, scale: { min: 1, max: 2 } } }' &
refused 11 "a rollout that cannot be measured is refused" "rollout needs" 'services: { x1: { image: a, port: 80, rollout: { check: / } } }' &
wait
cat "$dir"/[1-9] "$dir"/1[01]

for env in staging prod; do
    # The label is not used: this is a way to turn YAML into JSON without a cluster.
    kubectl kustomize k8s/$env | kubectl label --local -f - to=json -o json |
        jq -rs --arg env $env '
        [.[] | if .kind == "List" then .items[] else . end | select(.kind | IN("Deployment", "StatefulSet", "Rollout"))
         | {name: .metadata.name, pod: .spec.template.spec}] as $all
        | [$all[] | select((.pod | .securityContext.runAsNonRoot and .automountServiceAccountToken == false
             and .securityContext.seccompProfile.type == "RuntimeDefault"
             and all(.containers[]; .securityContext | .readOnlyRootFilesystem
                 and .allowPrivilegeEscalation == false and .capabilities.drop == ["ALL"])) | not) | .name] as $open
        | if ($all | length) < 2 then "FAIL  found no workloads in \($env)"
          elif $open == [] then "ok    all \($all | length) workloads in \($env) are locked down"
          else "FAIL  not locked down in \($env): \($open | join(", "))" end' >"$dir/lock-$env"
    cat "$dir/lock-$env"
done
if grep -q FAIL "$dir"/*; then exit 1; fi
echo "all good"
