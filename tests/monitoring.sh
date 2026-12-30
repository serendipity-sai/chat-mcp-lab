#!/usr/bin/env bash
# Tests the monitoring in the cluster: every source delivers numbers, and what
# should be blocked is blocked. Changes nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
grafana=http://localhost:3300
k() { kubectl --context k3d-chat "$@"; }

failed=0
check() { # check DESCRIPTION EXPECTED ACTUAL
    if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected '$2', got '$3'"; failed=1; fi
}
status() { curl -s -m 10 -o /dev/null -w '%{http_code}' "$@" || true; }
ip() { k -n "$1" get service "$2" -o jsonpath='{.spec.clusterIP}'; }

echo "# the login"
for _ in $(seq 30); do [ "$(status $grafana/api/health)" = 200 ] && break; sleep 1; done
check "Grafana answers" 200 "$(status $grafana/api/health)"
check "it shows nothing without a login" 401 "$(status $grafana/api/dashboards/uid/overview)"
check "the well-known default password is refused" 401 "$(status -u admin:admin $grafana/api/user)"

echo "# the numbers"
# Asked inside the Prometheus pod, because nothing else but Grafana can reach it.
yes() { ask "$1" | grep -c '=>' || true; } # 1 if the condition holds, else 0
ask() { k -n monitoring exec prometheus-0 -- promtool query instant http://localhost:9090 "$1"; }
for _ in $(seq 24); do down=$(ask 'up == 0'); [ -z "$down" ] && break; sleep 5; done
check "every source delivers numbers" "" "$down"
# Per service, because the number of copies changes.
check "every Rust service, in staging and prod" 1 "$(yes 'count(count by (env, service) (up{job="app"} == 1)) == 6')"
for job in database:2 pods:1 usage:1 computer:1 argocd:1 rollouts:1; do
    check "sources of kind ${job%:*}" 1 "$(yes "count(up{job=\"${job%:*}\"} == 1) == ${job#*:}")"
done
check "it can log in to both databases" 1 "$(yes 'sum(pg_up) == 2')"

echo "# the network rules"
from() { # from POD HOST PORT
    k -n monitoring exec "$1" -- nc -z -w 3 "$2" "$3" >/dev/null 2>&1 && echo open || echo blocked
}
kube=$(k get node -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
check "grafana    -> prometheus" open "$(from grafana-0 "$(ip monitoring prometheus)" 9090)"
check "grafana    -> internet" blocked "$(from grafana-0 1.1.1.1 443)"
check "grafana    -> Kubernetes API" blocked "$(from grafana-0 "$kube" 6443)"
check "prometheus -> internet" blocked "$(from prometheus-0 1.1.1.1 443)"
for env in staging prod; do
    check "prometheus -> $env request counts" open "$(from prometheus-0 "$(ip $env read-service)" 9100)"
    check "prometheus -> $env read-service itself" blocked "$(from prometheus-0 "$(ip $env read-service)" 8080)"
    check "prometheus -> $env db" blocked "$(from prometheus-0 "$(ip $env db)" 5432)"
    check "grafana    -> $env db" blocked "$(from grafana-0 "$(ip $env db)" 5432)"
done
check "the counts are not on the web page" 404 "$(status http://localhost:3100/api/read/metrics)"

echo "# the other locks"
for env in staging prod; do
    check "the $env monitoring login cannot read messages" 1 \
        "$(k -n $env exec db-0 -- psql -U chat_monitor -d chat -c 'SELECT * FROM messages' 2>&1 | grep -c 'permission denied')"
    check "it uses TLS 1.3 in $env" 1 "$(k -n $env exec db-0 -- psql -U postgres -d chat -Atc \
        "SELECT count(DISTINCT version) FROM pg_stat_ssl JOIN pg_stat_activity USING (pid) WHERE usename = 'chat_monitor' AND client_addr IS NOT NULL AND version = 'TLSv1.3'")"
done
check "prometheus may find pods in prod" yes \
    "$(k auth can-i list pods -n prod --as system:serviceaccount:monitoring:prometheus 2>/dev/null || true)"
check "prometheus may not find pods elsewhere" no \
    "$(k auth can-i list pods -n argocd --as system:serviceaccount:monitoring:prometheus 2>/dev/null || true)"
for who in prometheus kube-state-metrics; do
    for what in "get secrets" "create pods/exec" "delete pods" "get configmaps"; do
        # shellcheck disable=SC2086
        check "$who may not $what" no \
            "$(k auth can-i $what -A --as system:serviceaccount:monitoring:$who 2>/dev/null || true)"
    done
done
check "Grafana's port is open on this computer only" "127.0.0.1" \
    "$(docker port k3d-chat-serverlb 30300 | cut -d: -f1)"
[ "$(k -n argocd get application monitoring -o jsonpath='{.status.sync.status} {.status.health.status}')" = "Synced Healthy" ] &&
    echo "ok    monitoring matches GitHub" || { echo "FAIL  monitoring does not match GitHub"; failed=1; }

[ $failed = 0 ] && echo "all good" || exit 1
