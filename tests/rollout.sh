#!/usr/bin/env bash
# Releases a broken read-service in staging, and checks that it is refused by itself.
# The broken one starts and says it is healthy, but does not know the page for reading messages.
# While it is being tried, some requests in staging fail. That is the price of trying.
# Usage: tests/rollout.sh
set -euo pipefail
api=http://localhost:3100/api
k() { kubectl --context k3d-chat -n staging "$@"; }
argo() { kubectl --context k3d-chat -n argocd "$@"; }
phase() { k get rollout read-service -o jsonpath='{.status.phase}'; }

[ "$(phase)" = Healthy ] || { echo "read-service is not Healthy now: $(phase)"; exit 1; }
answers=$(mktemp)
# Argo CD would undo the broken version within seconds, so it has to look away for a moment.
restore() {
    kill "$load" 2>/dev/null || true
    rm -f "$answers"
    argo patch application staging --type merge -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}' >/dev/null
}
load=; trap restore EXIT
argo patch application staging --type json -p '[{"op":"remove","path":"/spec/syncPolicy/automated"}]' >/dev/null

while :; do curl -s -m 5 -o /dev/null -w '%{http_code}\n' "$api/read/messages"; sleep 0.1; done >"$answers" & load=$!
good=$(k get rollout read-service -o jsonpath='{.status.stableRS}')
k patch rollout read-service --type json \
    -p '[{"op":"replace","path":"/spec/template/spec/containers/0/env/0/value","value":"write"}]' >/dev/null
start=$SECONDS
echo "released a broken version"
while [ "$(phase)" != Degraded ] && [ $((SECONDS - start)) -lt 120 ]; do sleep 2; done

failed=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected '$2', got '$3'"; failed=1; fi; }
check "it was refused (after $((SECONDS - start)) seconds)" Degraded "$(phase)"
check "the old version is still the one in use" "$good" "$(k get rollout read-service -o jsonpath='{.status.stableRS}')"
echo "      $(k get rollout read-service -o jsonpath='{.status.message}')"
sleep 8 # the refused copy stops
before=$(wc -l <"$answers"); sleep 5
check "every request is answered again" 0 "$(tail -n +$((before + 1)) "$answers" | grep -vc '^200$' || true)"
echo "      while it was tried, $(grep -vc '^200$' "$answers" || true) of $(wc -l <"$answers") requests failed"

restore; trap - EXIT
for _ in $(seq 60); do [ "$(phase)" = Healthy ] && break; sleep 2; done
check "Argo CD put the right version back" Healthy "$(phase)"
[ $failed = 0 ] && echo "all good" || exit 1
