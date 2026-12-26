#!/usr/bin/env bash
# Creates the secrets of one namespace inside the cluster: scripts/k8s-secrets.sh staging
# Each environment gets its own passwords, token and certificates. They are made in
# memory-backed storage and never written to this folder. Existing ones are kept.
set -euo pipefail
cd "$(dirname "$0")/.."
ns=${1:?usage: $0 staging|prod|monitoring}
k() { kubectl --context k3d-chat -n "$ns" "$@"; }

# A random password in a secret of its own, unless it exists.
password_secret() {
    k get secret "$1" >/dev/null 2>&1 ||
        openssl rand -hex 24 | tr -d '\n' | k create secret generic "$1" --from-file=password=/dev/stdin
}
if [ "$ns" = monitoring ]; then password_secret grafana-admin; exit 0; fi
password_secret db-monitor

have=$(k get secret,configmap -l made-by=k8s-secrets -o name | wc -l)
if [ "$have" = 7 ]; then echo "secrets already exist in $ns"; exit 0; fi
if [ "$have" != 0 ]; then echo "only $have of 7 secrets exist in $ns: check before going on" >&2; exit 1; fi

tmp=$(mktemp -d /dev/shm/chat-secrets.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
SECRETS_DIR=$tmp scripts/setup-secrets.sh >/dev/null
source "$tmp/.env"
cd "$tmp"
# Files, not arguments: other users of this computer can see command arguments.
put() { printf %s "$2" > "$1"; }
put token "$MCP_TOKEN"
put admin "$DB_ADMIN_PASSWORD"; put reader "$DB_READER_PASSWORD"; put writer "$DB_WRITER_PASSWORD"
tls='sslmode=verify-full&sslrootcert=/certs/ca.crt'
put reader-url "postgres://chat_reader:$DB_READER_PASSWORD@db/chat?$tls"
put writer-url "postgres://chat_writer:$DB_WRITER_PASSWORD@db/chat?$tls"

# Split up, so that each program gets only what it needs.
{
    c() { kubectl create --dry-run=client -o yaml "$@"; echo ---; }
    c secret generic db-passwords --from-file=POSTGRES_PASSWORD=admin \
        --from-file=DB_READER_PASSWORD=reader --from-file=DB_WRITER_PASSWORD=writer
    c secret generic db-reader --from-file=url=reader-url
    c secret generic db-writer --from-file=url=writer-url
    c secret generic mcp-token --from-file=token
    c secret tls db-tls --cert=certs/db.crt --key=certs/db.key
    c secret tls mcp-server-tls --cert=certs/mcp-server.crt --key=certs/mcp-server.key
    c configmap ca --from-file=ca.crt=certs/ca.crt
} | kubectl label --local -f - made-by=k8s-secrets -o json | k create -f -
