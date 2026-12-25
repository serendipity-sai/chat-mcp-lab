#!/usr/bin/env bash
# Creates everything secret, on this computer only (git ignores both):
#   .env    random database passwords and the MCP token
#   certs/  a private certificate authority (CA) plus certificates for db and mcp-server
# Safe to run again: it never replaces files that exist.
set -euo pipefail
cd "${SECRETS_DIR:-$(dirname "$0")/..}" # k8s-secrets.sh sets SECRETS_DIR
umask 077

add() { # add NAME VALUE to .env unless it is already there
    grep -q "^$1=" .env 2>/dev/null || echo "$1=$2" >> .env
}
add APP_UID "$(id -u)"
add DB_ADMIN_PASSWORD "$(openssl rand -hex 24)"
add DB_READER_PASSWORD "$(openssl rand -hex 24)"
add DB_WRITER_PASSWORD "$(openssl rand -hex 24)"
add MCP_TOKEN "$(openssl rand -hex 32)"

if [ ! -e certs ]; then
    tmp=$(mktemp -d ./certs.XXXXXX)
    trap 'rm -rf "$tmp"' EXIT
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 825 \
        -subj "/CN=chat-mcp-lab CA" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" \
        -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null

    issue() { # issue NAME SUBJECT_ALT_NAMES
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 825 \
            -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" \
            -subj "/CN=$1" -keyout "$tmp/$1.key" -out "$tmp/$1.crt" \
            -addext "basicConstraints=critical,CA:FALSE" \
            -addext "extendedKeyUsage=serverAuth" -addext "subjectAltName=$2" 2>/dev/null
    }
    issue db "DNS:db"
    issue mcp-server "DNS:mcp-server,DNS:localhost,IP:127.0.0.1"

    rm "$tmp/ca.key" # nobody can sign more certificates with this CA, including us
    chmod 755 "$tmp"; chmod 644 "$tmp"/*.crt
    mv "$tmp" certs
    trap - EXIT
fi
echo "Ready: .env and certs/"
