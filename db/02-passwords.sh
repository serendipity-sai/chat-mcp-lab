#!/usr/bin/env bash
# Gives the logins the random passwords from .env.
set -euo pipefail
psql -v ON_ERROR_STOP=1 -q -U postgres -d chat <<'SQL'
\getenv admin POSTGRES_PASSWORD
\getenv reader DB_READER_PASSWORD
\getenv writer DB_WRITER_PASSWORD
ALTER ROLE postgres PASSWORD :'admin';
ALTER ROLE chat_reader LOGIN PASSWORD :'reader';
ALTER ROLE chat_writer LOGIN PASSWORD :'writer';
SQL
echo "database passwords set"
