#!/usr/bin/env bash
# Runs the migration + security tests against a throwaway local PostgreSQL database.
# Usage: PGHOST=... PGUSER=postgres ./supabase/tests/run.sh
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DB=hiriza_test
psql -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $DB" -c "create database $DB"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/00_supabase_stubs.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0001_foundation.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0002_admin_accounts.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0003_assessments.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0004_avatars_admin_views_api_keys.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0005_oa_v2.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0006_ai_interview_v2.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/../migrations/0007_voice_camera_integrity.sql" -q
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/01_rls_tests.sql"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/02_admin_accounts_tests.sql"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/03_assessment_tests.sql"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/04_privacy_keys_tests.sql"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/05_oa_v2_tests.sql"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/06_ai_interview_v2_tests.sql"
psql -v ON_ERROR_STOP=1 -d $DB -f "$DIR/07_voice_camera_tests.sql"
