#!/usr/bin/env bash
# Tests the app in the cluster: it works, and what should be blocked is blocked.
# Usage: tests/k8s.sh [staging|prod]
# Run scripts/k8s-up.sh first. It creates its own user and deletes it at the end.
set -euo pipefail
cd "$(dirname "$0")/.."
env=${1:-staging}
case $env in
    staging) api=http://localhost:3100/api other=prod ;;
    prod) api=http://localhost:3200/api other=staging ;;
    *) echo "usage: $0 [staging|prod]" >&2; exit 2 ;;
esac
k() { kubectl --context k3d-chat -n "$env" "$@"; }

failed=0
check() { # check DESCRIPTION EXPECTED ACTUAL
    if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected '$2', got '$3'"; failed=1; fi
}
send() { curl -s -m 10 -H 'Content-Type: application/json' "$@"; }
status() { send -o /dev/null -w '%{http_code}' "$@" || true; }
id_of() { grep -o '"id":[0-9]*' | head -1 | cut -d: -f2; }

for _ in $(seq 30); do [ "$(status $api/read/stats)" = 200 ] && break; sleep 1; done
[ "$(status $api/read/stats)" = 200 ] || { echo "FAIL  $env does not answer at $api"; exit 1; }

echo "# the app works"
name="k8s-$$-$RANDOM"
user=$(send $api/user/users -d "{\"name\":\"$name\"}" | id_of)
trap 'status -X DELETE $api/user/users/$user >/dev/null; k delete pod test-agent --ignore-not-found --wait=false >/dev/null' EXIT
message=$(send $api/write/messages -d "{\"user_id\":$user,\"body\":\"hello\"}" | id_of)
check "a message can be sent and read" 1 "$(send "$api/read/messages?author=$name" | grep -c '"body":"hello"')"
check "a message can be deleted" 204 "$(status -X DELETE $api/write/messages/$message)"

# The agent image is only used here, so it is built here.
docker build -q -t ghcr.io/serendipity-sai/chat-agent:local agent >/dev/null
k3d image import -c chat ghcr.io/serendipity-sai/chat-agent:local >/dev/null 2>&1
k delete pod test-agent --ignore-not-found >/dev/null
k apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: { name: test-agent, labels: { app: agent } }
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext: { runAsNonRoot: true, runAsUser: 65534, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: agent
      image: ghcr.io/serendipity-sai/chat-agent:local
      command: [sleep, "300"]
      securityContext: { allowPrivilegeEscalation: false, capabilities: { drop: [ALL] } }
      env:
        - { name: MCP_URL, value: "https://mcp-server:8000/mcp" }
        - { name: CA_CERT, value: /certs/ca.crt }
        - name: MCP_TOKEN
          valueFrom: { secretKeyRef: { name: mcp-token, key: token } }
      volumeMounts: [{ name: ca, mountPath: /certs }]
  volumes: [{ name: ca, configMap: { name: ca } }]
YAML
k wait --for=condition=Ready pod/test-agent --timeout 60s >/dev/null
check "the agent sees the MCP tools" 1 \
    "$(k exec test-agent -- python agent.py --list-tools 2>/dev/null | grep -c 'get_chat_stats, read_messages')"

echo "# the network rules"
# An address is used where possible, so that a failed name lookup cannot look like a block.
ip() { k get service "$1" -o jsonpath='{.spec.clusterIP}'; }
from_python() { # from_python POD HOST PORT
    k exec "$1" -- python -c "
import socket, sys
try: socket.create_connection((sys.argv[1], int(sys.argv[2])), 3); print('open')
except OSError: print('blocked')" "$2" "$3"
}
from_bash() { # from_bash SERVICE HOST PORT
    k exec "$(k get pod -l "app=$1" --field-selector status.phase=Running -o name | head -1)" -- timeout 3 bash -c "</dev/tcp/$2/$3" 2>/dev/null && echo open || echo blocked
}
db=$(ip db) read=$(ip read-service) write=$(ip write-service) mcp=$(ip mcp-server)
kube=$(kubectl --context k3d-chat get service kubernetes -o jsonpath='{.spec.clusterIP}')
check "read-service  -> db" open "$(from_bash read-service "$db" 5432)"
check "mcp-server    -> read-service" open "$(from_python deploy/mcp-server "$read" 8080)"
check "agent         -> mcp-server" open "$(from_python test-agent "$mcp" 8000)"
check "mcp-server    -> write-service" blocked "$(from_python deploy/mcp-server "$write" 8080)"
check "mcp-server    -> db" blocked "$(from_python deploy/mcp-server "$db" 5432)"
check "mcp-server    -> internet" blocked "$(from_python deploy/mcp-server 1.1.1.1 443)"
check "agent         -> db" blocked "$(from_python test-agent "$db" 5432)"
check "agent         -> read-service" blocked "$(from_python test-agent "$read" 8080)"
check "read-service  -> write-service" blocked "$(from_bash read-service "$write" 8080)"
check "write-service -> internet" blocked "$(from_bash write-service 1.1.1.1 443)"
check "write-service -> Kubernetes API" blocked "$(from_bash write-service "$kube" 443)"
check "db            -> internet" blocked \
    "$(k exec db-0 -- timeout 3 bash -c '</dev/tcp/1.1.1.1/443' 2>/dev/null && echo open || echo blocked)"

other_db=$(kubectl --context k3d-chat -n $other get service db -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)
if [ -n "$other_db" ]; then
    check "read-service  -> the $other db" blocked "$(from_bash read-service "$other_db" 5432)"
fi

echo "# quantum-safe encryption"
# Prints the key exchange that a TLS server agrees to when offered GROUPS, or "refused".
tls_group() { # tls_group POD GROUPS S_CLIENT_ARGS...
    local pod=$1 groups=$2; shift 2
    k exec "$pod" -- timeout 5 openssl s_client -groups "$groups" "$@" </dev/null 2>/dev/null |
        sed -n 's/^Negotiated TLS1.3 group: //p' | grep -v '<NULL>' || echo refused
}
check "Postgres uses post-quantum key exchange" X25519MLKEM768 \
    "$(tls_group db-0 X25519MLKEM768:X25519 -starttls postgres -connect localhost:5432)"
check "Postgres refuses the older key exchange" refused \
    "$(tls_group db-0 X25519 -starttls postgres -connect localhost:5432)"
check "the MCP server uses post-quantum key exchange" X25519MLKEM768 \
    "$(tls_group deploy/mcp-server X25519MLKEM768:X25519 -connect localhost:8000)"

echo "# the other locks"
check "MCP refuses a missing token" 401 "$(k exec deploy/mcp-server -- python -c "
import ssl, urllib.request, urllib.error
try: print(urllib.request.urlopen('https://localhost:8000/mcp', b'{}', context=ssl._create_unverified_context()).status)
except urllib.error.HTTPError as e: print(e.code)")"
check "Postgres refuses writes from chat_reader" 1 \
    "$(k exec db-0 -- psql -U chat_reader -d chat -c 'DELETE FROM messages' 2>&1 | grep -c 'permission denied')"
check "no pod has a Kubernetes API token" 0 \
    "$(k get pods -o yaml | grep -c 'kube-api-access' || true)"
for ns in staging prod; do
    check "a root/privileged pod is refused in $ns" 1 "$(kubectl --context k3d-chat -n $ns run bad --image=busybox --privileged \
        --dry-run=server 2>&1 | grep -c 'violates PodSecurity')"
done
check "Secrets are encrypted on disk" 1 \
    "$(docker exec k3d-chat-server-0 k3s secrets-encrypt status | grep -c 'Encryption Status: Enabled')"
check "ports are open on this computer only" "" \
    "$(docker ps --filter label=k3d.cluster=chat --format '{{.Ports}}' | tr ',' '\n' | grep -- '->' | grep -v '127\.0\.0\.1:' || true)"

echo "# rollouts"
check "read-service runs a tested version" Healthy "$(k get rollout read-service -o jsonpath='{.status.phase}' 2>/dev/null)"
for what in "get secrets" "create pods" "create jobs" "create rolebindings"; do
    # shellcheck disable=SC2086
    check "Argo Rollouts may not $what" no "$(k auth can-i $what --as system:serviceaccount:argo-rollouts:argo-rollouts 2>/dev/null || true)"
done

echo "# scaling"
for name in ui read-service; do
    k wait hpa/$name --for=condition=ScalingActive --timeout 60s >/dev/null 2>&1 || true
    check "Kubernetes can see how busy $name is" True \
        "$(k get hpa $name -o jsonpath='{.status.conditions[?(@.type=="ScalingActive")].status}' 2>/dev/null)"
done

echo "# Argo CD"
argo() { kubectl --context k3d-chat -n argocd "$@"; }
can() { # can NAMESPACE VERB THING: may the part of Argo CD that deploys do this?
    kubectl --context k3d-chat -n "$1" auth can-i "$2" "$3" \
        --as system:serviceaccount:argocd:argocd-application-controller 2>/dev/null || true
}
check "$env matches GitHub" "Synced Healthy" \
    "$(argo get application "$env" -o jsonpath='{.status.sync.status} {.status.health.status}')"
check "it may deploy to $env" yes "$(can "$env" update deployments)"
check "it may set up scaling in $env" yes "$(can "$env" update horizontalpodautoscalers.autoscaling)"
check "it cannot read the app's secrets" no "$(can "$env" get secrets)"
check "it cannot open a shell in the app" no "$(can "$env" create pods/exec)"
check "it cannot deploy outside staging and prod" no "$(can kube-system create deployments)"
check "it cannot give itself more rights" no "$(can "$env" create rolebindings)"
check "its default project allows nothing" "" \
    "$(argo get appproject default -o jsonpath='{.spec.sourceRepos[*]}{.spec.destinations[*]}{.spec.clusterResourceWhitelist[*]}')"
# The old page keeps running meanwhile, because the new image does not exist.
image() { k get deployment ui -o jsonpath='{.spec.template.spec.containers[0].image}'; }
before=$(image)
k set image deployment/ui ui=ghcr.io/serendipity-sai/chat-ui:changed-by-hand >/dev/null
for _ in $(seq 30); do [ "$(image)" = "$before" ] && break; sleep 1; done
check "it undoes a change made by hand" "$before" "$(image)"

[ $failed = 0 ] && echo "all good" || exit 1
