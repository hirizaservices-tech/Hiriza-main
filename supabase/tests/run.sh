#!/usr/bin/env bash
# Runs the migration + security tests against a throwaway local PostgreSQL database.
# Usage: PGUSER=postgres PGPORT=5432 ./supabase/tests/run.sh (loopback only)
#
# The stubs file stands in for the parts Supabase provides (auth, storage, vault, roles), so the
# migrations and every Row Level Security rule can be exercised on a plain PostgreSQL server.
set -euo pipefail

# This destructive test harness may only use a loopback PostgreSQL server.
# It recreates the dedicated hiriza_test database and must never target staging/production.
case "${PGHOST:-127.0.0.1}" in
  localhost|127.0.0.1|::1) ;;
  *) echo "Refusing remote PostgreSQL host: ${PGHOST}" >&2; exit 1 ;;
esac
case "${PGHOSTADDR:-127.0.0.1}" in
  127.0.0.1|::1) ;;
  *) echo "Refusing remote PostgreSQL address: ${PGHOSTADDR}" >&2; exit 1 ;;
esac
unset PGSERVICE PGSERVICEFILE
export PGHOST=127.0.0.1
export PGHOSTADDR=127.0.0.1
DIR="$(cd "$(dirname "$0")" && pwd)"
DB=hiriza_test
psql -h 127.0.0.1 -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $DB" -c "create database $DB"
psql -h 127.0.0.1 -v ON_ERROR_STOP=1 -d $DB -f "$DIR/00_supabase_stubs.sql" -q

# Migrations, in order. Adding a migration means adding a line here.
for m in "$DIR"/../migrations/*.sql; do
  psql -h 127.0.0.1 -v ON_ERROR_STOP=1 -d $DB -f "$m" -q
done

# Test files, in order of their numeric prefix. Later files build on the
# fixtures earlier ones create (08 onward share one company-side story).
for t in "$DIR"/[0-9][0-9]_*.sql; do
  case "$(basename "$t")" in 00_*) continue ;; esac
  psql -h 127.0.0.1 -v ON_ERROR_STOP=1 -d $DB -f "$t"
done

echo
echo "===================================================="
echo " ALL HIRIZA MIGRATION AND SECURITY TESTS PASSED"
echo "===================================================="
