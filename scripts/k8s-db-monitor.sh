#!/usr/bin/env bash
# Creates the database login that the monitoring uses: scripts/k8s-db-monitor.sh staging
# It can see statistics, but no table. Safe to run again, also on a database with data.
set -euo pipefail
ns=${1:?usage: $0 staging|prod}
k() { kubectl --context k3d-chat -n "$ns" "$@"; }

password=$(k get secret db-monitor -o jsonpath='{.data.password}' | base64 -d)
[[ $password =~ ^[0-9a-f]{48}$ ]] || { echo "unexpected password in $ns/db-monitor" >&2; exit 1; }
# Through standard input, so that the password is not in a command argument.
k exec -i db-0 -- psql -v ON_ERROR_STOP=1 -q -U postgres -d chat <<SQL
SET log_statement = 'none';
SELECT 'CREATE ROLE chat_monitor' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'chat_monitor') \gexec
ALTER ROLE chat_monitor LOGIN CONNECTION LIMIT 5 PASSWORD '$password';
GRANT pg_monitor TO chat_monitor;
SQL
echo "chat_monitor is ready in $ns"
