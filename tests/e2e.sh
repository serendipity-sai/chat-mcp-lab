#!/usr/bin/env bash
# End-to-end test of the running project: scripts/setup-secrets.sh, docker compose up, then this.
# It creates its own user and deletes it at the end, so existing data is left alone.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
api=http://localhost:3000/api

check() { # check DESCRIPTION EXPECTED ACTUAL
    if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected '$2', got '$3'"; exit 1; fi
}
send() { curl -s -m 10 -H 'Content-Type: application/json' "$@"; }
status() { send -o /dev/null -w '%{http_code}' "$@" || true; }
id_of() { grep -o '"id":[0-9]*' | head -1 | cut -d: -f2; }

for _ in $(seq 30); do [ "$(status $api/read/stats)" = 200 ] && break; sleep 1; done

name="e2e-$$-$RANDOM"
user=$(send $api/user/users -d "{\"name\":\"$name\"}" | id_of)
trap 'status -X DELETE $api/user/users/$user >/dev/null' EXIT
check "duplicate user is refused" 409 "$(status $api/user/users -d "{\"name\":\"$name\"}")"

message=$(send $api/write/messages -d "{\"user_id\":$user,\"body\":\"first\"}" | id_of)
check "message can be edited" 204 "$(status -X PUT $api/write/messages/$message -d '{"body":"second"}')"
check "edit is visible" 1 "$(send "$api/read/messages?author=$name" | grep -c '"body":"second"')"
check "message can be deleted" 204 "$(status -X DELETE $api/write/messages/$message)"
check "deleted message is gone" 404 "$(status -X DELETE $api/write/messages/$message)"
check "read-service cannot write" 405 "$(status $api/read/messages -d '{}')"

mcp() {
    status --cacert certs/ca.crt -H 'Accept: application/json, text/event-stream' "$@" https://localhost:8000/mcp \
        -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"e2e","version":"1"}}}'
}
check "MCP refuses a missing token" 401 "$(mcp)"
check "MCP accepts the right token" 200 "$(mcp -H "Authorization: Bearer $MCP_TOKEN")"
check "agent sees the MCP tools" 1 \
    "$(docker compose run --rm -T agent python agent.py --list-tools 2>/dev/null | grep -c 'get_chat_stats, read_messages')"

check "Postgres refuses writes from chat_reader" 1 \
    "$(docker compose exec -T db psql -U chat_reader -d chat -c 'DELETE FROM messages' 2>&1 | grep -c 'permission denied')"
tls_group() { # tls_group SERVICE GROUPS S_CLIENT_ARGS...: the key exchange agreed, or "refused"
    local service=$1 groups=$2; shift 2
    docker compose exec -T "$service" timeout 5 openssl s_client -groups "$groups" "$@" </dev/null 2>/dev/null |
        sed -n 's/^Negotiated TLS1.3 group: //p' | grep -v '<NULL>' || echo refused
}
check "Postgres uses post-quantum key exchange" X25519MLKEM768 \
    "$(tls_group db X25519MLKEM768:X25519 -starttls postgres -connect localhost:5432)"
check "Postgres refuses the older key exchange" refused \
    "$(tls_group db X25519 -starttls postgres -connect localhost:5432)"
check "MCP uses post-quantum key exchange" X25519MLKEM768 \
    "$(tls_group mcp-server X25519MLKEM768:X25519 -connect localhost:8000)"
check "MCP server cannot reach Postgres" blocked \
    "$(docker compose exec -T mcp-server python -c "
import socket
try: socket.create_connection(('db', 5432), 3); print('connected')
except OSError: print('blocked')")"
echo "all good"
