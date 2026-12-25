#!/usr/bin/env bash
# Sets the passwords from .env on a database that already exists.
# (A brand-new database gets them from db/02-passwords.sh.)
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose exec -T db bash /docker-entrypoint-initdb.d/02-passwords.sh
