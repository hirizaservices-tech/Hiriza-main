#!/usr/bin/env node
// Cross-platform runner for the HIRIZA migration + SQL test suite (Windows, macOS, Linux).
//
// It does exactly what supabase/tests/run.sh does, in the same order, with the same
// ON_ERROR_STOP behaviour, and stops at the first failing file:
//   1. drop and recreate the throwaway database "hiriza_test"
//   2. load 00_supabase_stubs.sql (stand-ins for Supabase auth, storage, vault, roles)
//   3. apply every supabase/migrations/*.sql in filename order
//   4. run every supabase/tests/NN_*.sql (except 00_) in filename order
//
// Usage:
//   npm run test:db                      auto: local psql if on PATH, otherwise Docker
//   npm run test:db -- --local           use psql on PATH against local loopback PostgreSQL
//   npm run test:db -- --docker          start a disposable postgres:16 container
//
// Docker mode needs only Docker Desktop (no bash, no psql on the host). Files are streamed
// to psql inside the container over stdin, so Windows paths and CRLF checkouts are not an
// issue. The container is removed afterwards. It never connects to a Supabase project.
//
// Note: `supabase test db` is NOT a substitute. It runs pgTAP files against the real
// Supabase auth schema, and 00_supabase_stubs.sql would try to recreate auth.users there.
import { spawnSync } from 'node:child_process';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const TESTS = dirname(fileURLToPath(import.meta.url));
const MIGRATIONS = join(TESTS, '..', 'migrations');
const DB = 'hiriza_test';
const IMAGE = process.env.HIRIZA_PG_IMAGE || 'postgres:16';

const args = new Set(process.argv.slice(2));
const forced = args.has('--docker') ? 'docker' : args.has('--local') ? 'local' : null;

function has(cmd, cmdArgs) {
  const r = spawnSync(cmd, cmdArgs, { stdio: 'ignore' });
  return !r.error && r.status === 0;
}

function sleep(ms) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

function fail(message) {
  console.error(`\n${message}`);
  process.exit(1);
}

// Plain code-point sort, which matches the C-locale glob order of run.sh for these names.
const byName = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const migrations = readdirSync(MIGRATIONS).filter((f) => f.endsWith('.sql')).sort(byName);
const tests = readdirSync(TESTS)
  .filter((f) => /^\d\d_.*\.sql$/.test(f) && !f.startsWith('00_'))
  .sort(byName);
if (migrations.length === 0) fail('No migrations found in supabase/migrations.');

let mode = forced;
if (!mode) mode = has('psql', ['--version']) ? 'local' : 'docker';

let container = null;
function cleanup() {
  if (container) {
    spawnSync('docker', ['rm', '-f', container], { stdio: 'ignore' });
    container = null;
  }
}
process.on('exit', cleanup);
process.on('SIGINT', () => process.exit(130));

/** Runs psql with the given arguments; SQL, if given, is fed on stdin. */
function psql(psqlArgs, sql) {
  const base = ['-X', '-v', 'ON_ERROR_STOP=1', ...psqlArgs];
  const r =
    mode === 'docker'
      ? spawnSync('docker', ['exec', '-i', container, 'psql', '-h', '127.0.0.1', '-U', 'postgres', ...base], {
          input: sql,
          stdio: [sql === undefined ? 'ignore' : 'pipe', 'inherit', 'inherit'],
        })
      : spawnSync('psql', ['-h', '127.0.0.1', ...base], {
          input: sql,
          env: {
            ...process.env,
            PGHOST: '127.0.0.1',
            PGHOSTADDR: '127.0.0.1',
          },
          stdio: [sql === undefined ? 'ignore' : 'pipe', 'inherit', 'inherit'],
        });
  if (r.error) fail(`Could not start ${mode === 'docker' ? 'docker' : 'psql'}: ${r.error.message}`);
  return r.status === 0;
}

function runFile(label, path, quiet) {
  console.log(`\n--- ${label}`);
  const sql = readFileSync(path, 'utf8');
  // "-f -" reads the script from stdin, so psql reports errors with real line numbers.
  if (!psql(['-d', DB, ...(quiet ? ['-q'] : []), '-f', '-'], sql)) fail(`FAILED: ${label}`);
}

if (mode === 'docker') {
  if (!has('docker', ['version'])) {
    fail(forced
      ? 'Docker is not available (no running Docker daemon). Start Docker Desktop, or run with --local.'
      : 'Neither psql nor a running Docker daemon is available. Install Docker Desktop, or install the PostgreSQL client tools and set PGUSER/PGPASSWORD.');
  }
  container = `hiriza-sqltest-${process.pid}`;
  console.log(`Starting ${IMAGE} as ${container} ...`);
  const run = spawnSync(
    'docker',
    ['run', '-d', '--rm', '--name', container, '-e', 'POSTGRES_HOST_AUTH_METHOD=trust', IMAGE],
    { stdio: ['ignore', 'ignore', 'inherit'] },
  );
  if (run.status !== 0) fail(`Could not start the ${IMAGE} container (is Docker running, and can it pull the image?).`);
  // The image first runs a temporary server that listens on the Unix socket only, then
  // restarts. Connecting over TCP (-h 127.0.0.1) therefore succeeds only on the final server.
  const deadline = Date.now() + 60_000;
  let ready = false;
  while (Date.now() < deadline) {
    const r = spawnSync('docker', ['exec', container, 'psql', '-h', '127.0.0.1', '-U', 'postgres', '-d', 'postgres', '-Atc', 'select 1'], {
      encoding: 'utf8',
    });
    if (r.status === 0 && r.stdout.trim() === '1') {
      ready = true;
      break;
    }
    sleep(1000);
  }
  if (!ready) fail('PostgreSQL in the container did not become ready within 60 seconds.');
}

console.log(`Mode: ${mode}. ${migrations.length} migrations, ${tests.length} test files.`);
console.log('The local test runner recreates the disposable hiriza_test database; do not store user data in it.');
if (mode === 'local') {
  console.log(`Database target: 127.0.0.1:${process.env.PGPORT || '5432'}/${DB} (disposable local test database)`);
}
if (!psql(['-d', 'postgres', '-c', `drop database if exists ${DB}`, '-c', `create database ${DB}`])) {
  fail(`Could not recreate the ${DB} database.`);
}
runFile('00_supabase_stubs.sql', join(TESTS, '00_supabase_stubs.sql'), true);
for (const m of migrations) runFile(`migration ${m}`, join(MIGRATIONS, m), true);
for (const t of tests) runFile(`test ${t}`, join(TESTS, t), false);

console.log('\n====================================================');
console.log(' ALL HIRIZA MIGRATION AND SECURITY TESTS PASSED');
console.log(`  ${migrations.length} migrations applied, ${tests.length} test files passed`);
console.log('====================================================');
