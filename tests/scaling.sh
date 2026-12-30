#!/usr/bin/env bash
# Keeps staging busy for a minute and a half, and checks that it gets more copies
# without losing a single request. It only reads. About 5 minutes later the extra copies stop.
# Usage: tests/scaling.sh
set -euo pipefail
api=http://localhost:3100/api
k() { kubectl --context k3d-chat -n staging "$@"; }
copies() { k get pods -l "app=$1" --no-headers | grep -c ' 1/1 .*Running' || true; }

k wait hpa/ui hpa/read-service --for=condition=ScalingActive --timeout 90s >/dev/null
answers=$(mktemp); trap 'kill $load 2>/dev/null || true; rm -f "$answers"' EXIT
echo "before: ui $(copies ui), read-service $(copies read-service)"

timeout 90 curl -sZ --parallel-max 30 -m 10 -o /dev/null -w '%{http_code}\n' \
    "$api/read/messages?limit=[1-200]&n=[1-100000]" >"$answers" 2>/dev/null &
load=$!
most_ui=0 most_read=0
while kill -0 $load 2>/dev/null; do
    sleep 10
    ui=$(copies ui) read=$(copies read-service)
    [ "${ui:-0}" -gt $most_ui ] && most_ui=$ui
    [ "${read:-0}" -gt $most_read ] && most_read=$read
    echo "busy:   ui $ui, read-service $read, $(wc -l <"$answers") requests"
done

failed=0
total=$(wc -l <"$answers") bad=$(grep -vc '^200$' "$answers" || true)
if [ "$most_read" -ge 2 ]; then echo "ok    read-service got more copies ($most_read)"; else echo "FAIL  read-service stayed at $most_read"; failed=1; fi
if [ "$total" -gt 0 ] && [ "$bad" = 0 ]; then echo "ok    all $total requests were answered"
else echo "FAIL  $bad of $total requests failed: $(sort "$answers" | uniq -c | tr '\n' ' ')"; failed=1; fi
[ $failed = 0 ] && echo "all good" || exit 1
