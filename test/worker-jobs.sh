#!/bin/bash
# Test suite for the worker service: it runs Solid Queue's bin/jobs and its healthcheck reads this
# container's process heartbeats in solid_queue_processes (GitHub #29, thecore ADR 0017).
# Usage: bash test/worker-jobs.sh
# Needs a PostgreSQL server (WORKER_JOBS_TEST_PG, default postgres://postgres:postgres@db:5432) and
# a Ruby with the pg gem; it creates and drops its own database. No docker daemon needed.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

PASS=0; FAIL=0

ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

assert_eq() {
  local actual="$1" expected="$2" label="$3"
  if [[ "$actual" == "$expected" ]]; then ok "$label"
  else fail "$label — expected: '$expected', got: '$actual'"; fi
}

# Prints the value of the first key named KEY, at any depth, inside one service of a compose file.
service_key() {
  local file="$1" service="$2" key="$3"
  awk -v svc="  $service:" -v key="$key:" '
    $0 == svc { inside = 1; next }
    inside && /^  [^ ]/ { inside = 0 }
    inside { line = $0; sub(/^ +/, "", line)
             if (index(line, key) == 1) { sub(/^[^:]+: */, "", line); print line; exit } }
  ' "$file"
}

TMP=$(mktemp -d)
PG_SERVER="${WORKER_JOBS_TEST_PG:-postgres://postgres:postgres@db:5432}"
TEST_DB="thecore_devcontainer_test_worker_jobs_$$"
DB_URL="$PG_SERVER/$TEST_DB?pool=30"

psql_ruby() { # runs SQL on DB (default: the test database) through the pg gem
  local sql="$1" db="${2:-$TEST_DB}"
  ruby -rpg -e 'c = PG.connect(ARGV[0]); c.exec(ARGV[1]); c.close' "$PG_SERVER/$db" "$sql"
}

cleanup() {
  psql_ruby "DROP DATABASE IF EXISTS $TEST_DB" postgres >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT

# ── healthcheck against a real PostgreSQL ─────────────────────────────────────
echo "Healthcheck (docker/healthcheck-jobs.rb) on solid_queue_processes"

psql_ruby "CREATE DATABASE $TEST_DB" postgres
# Same columns as thecore_background_jobs' create_solid_queue_tables migration.
psql_ruby 'CREATE TABLE solid_queue_processes (
  id bigserial PRIMARY KEY, kind varchar NOT NULL, last_heartbeat_at timestamp(6) NOT NULL,
  supervisor_id bigint, pid integer NOT NULL, hostname varchar, metadata text,
  created_at timestamp(6) NOT NULL, name varchar NOT NULL)'

HOST=$(hostname)
ALIVE_PID=$$
sleep 0 & DEAD_PID=$!; wait "$DEAD_PID" # a pid that no longer runs

# ROW kind pid hostname age_seconds [supervisor_row_id]: inserts one process row, prints its id.
row() {
  local kind="$1" pid="$2" host="$3" age="$4" sup="${5:-NULL}"
  ruby -rpg -e '
    c = PG.connect(ARGV[0])
    at = (Time.now.utc - Integer(ARGV[4])).strftime("%Y-%m-%d %H:%M:%S.%6N")
    sup = ARGV[5] == "NULL" ? nil : ARGV[5]
    puts c.exec_params("INSERT INTO solid_queue_processes (kind, pid, hostname, last_heartbeat_at, supervisor_id, created_at, name)
      VALUES ($1, $2, $3, $4, $5, $4, gen_random_uuid()::varchar) RETURNING id",
      [ARGV[1], ARGV[2], ARGV[3], at, sup]).getvalue(0, 0)' "$PG_SERVER/$TEST_DB" "$kind" "$pid" "$host" "$age" "$sup"
}
clear_rows() { psql_ruby "DELETE FROM solid_queue_processes"; }

# Runs the healthcheck, prints its exit code; its output goes to $TMP/out.
healthcheck() {
  local rc=0
  DATABASE_URL="${HC_DATABASE_URL:-$DB_URL}" ruby "$ROOT/docker/healthcheck-jobs.rb" >"$TMP/out" 2>&1 || rc=$?
  echo "$rc"
}

clear_rows
assert_eq "$(healthcheck)" "1" "no process rows at all: unhealthy"
grep -q "no live Solid Queue supervisor" "$TMP/out" && ok "says why when absent" || fail "says why when absent: $(cat "$TMP/out")"

clear_rows
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "$HOST" 5)
row Worker "$ALIVE_PID" "$HOST" 5 "$sup" >/dev/null
assert_eq "$(healthcheck)" "0" "fresh supervisor and worker of this container, both running: healthy"
assert_eq "$(THECORE_JOBS_HEALTHCHECK_MAX_AGE=2 healthcheck)" "1" "same rows older than THECORE_JOBS_HEALTHCHECK_MAX_AGE: unhealthy"

clear_rows
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "$HOST" 400)
row Worker "$ALIVE_PID" "$HOST" 400 "$sup" >/dev/null
assert_eq "$(healthcheck)" "1" "stale heartbeats (400 s, past the 150 s default): unhealthy"

clear_rows
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "$HOST" 5)
row Worker "$ALIVE_PID" "$HOST" 400 "$sup" >/dev/null
assert_eq "$(healthcheck)" "1" "fresh supervisor, stale worker: unhealthy"
grep -q "no live worker" "$TMP/out" && ok "says the worker is missing" || fail "says the worker is missing: $(cat "$TMP/out")"

clear_rows
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "another-container" 5)
row Worker "$ALIVE_PID" "another-container" 5 "$sup" >/dev/null
assert_eq "$(healthcheck)" "1" "fresh rows of another container only: unhealthy"

clear_rows
sup=$(row "Supervisor(fork)" "$DEAD_PID" "$HOST" 5)
row Worker "$ALIVE_PID" "$HOST" 5 "$sup" >/dev/null
assert_eq "$(healthcheck)" "1" "fresh row but the supervisor's pid is gone (killed supervisor): unhealthy"

clear_rows
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "$HOST" 5)
row Worker "$DEAD_PID" "$HOST" 5 "$sup" >/dev/null
assert_eq "$(healthcheck)" "1" "fresh row but the worker's pid is gone: unhealthy"

clear_rows
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "$HOST" 5)
other=$(row "Supervisor(fork)" "$ALIVE_PID" "another-container" 5)
row Worker "$ALIVE_PID" "$HOST" 5 "$other" >/dev/null
row Dispatcher "$ALIVE_PID" "$HOST" 5 "$sup" >/dev/null
assert_eq "$(healthcheck)" "1" "supervisor with a dispatcher but no worker of its own: unhealthy"

clear_rows
sup=$(row "Supervisor(fork)" "$DEAD_PID" "$HOST" 60)
row Worker "$DEAD_PID" "$HOST" 60 "$sup" >/dev/null
sup=$(row "Supervisor(fork)" "$ALIVE_PID" "$HOST" 5)
row Worker "$ALIVE_PID" "$HOST" 5 "$sup" >/dev/null
assert_eq "$(healthcheck)" "0" "restarted supervisor next to the previous run's leftover rows: healthy"

assert_eq "$(HC_DATABASE_URL="postgres://postgres:postgres@127.0.0.1:1/x" healthcheck)" "1" \
  "database unreachable: unhealthy"
grep -q "cannot read solid_queue_processes" "$TMP/out" && ok "says the database can't be read" \
  || fail "says the database can't be read: $(cat "$TMP/out")"

# ── the image: entrypoint runs bin/jobs, healthcheck wrapper uses the app's bundle ──
echo "Entrypoint and healthcheck wrapper"

# Fake app dir with a bundle that records how it was called, and which process it is.
mkdir -p "$TMP/app" "$TMP/bin"
cat >"$TMP/bin/bundle" <<'EOF'
#!/bin/bash
echo "pwd=$(pwd) pid=$$ args=$*" >>"$BUNDLE_LOG"
EOF
chmod +x "$TMP/bin/bundle"

: >"$TMP/bundle.log"
rc=0
PATH="$TMP/bin:$PATH" BUNDLE_LOG="$TMP/bundle.log" THECORE_APP_DIR="$TMP/app" \
  bash -c 'echo $$ >"$1"; exec bash "$0"' "$ROOT/docker/entrypoint-jobs.sh" "$TMP/pid" >/dev/null || rc=$?
pid=$(cat "$TMP/pid")
assert_eq "$rc" "0" "entrypoint-jobs.sh runs"
assert_eq "$(cat "$TMP/bundle.log")" "pwd=$TMP/app pid=$pid args=exec bin/jobs" \
  "entrypoint execs 'bundle exec bin/jobs' in the app dir, so the supervisor gets docker's SIGTERM"

: >"$TMP/bundle.log"
rc=0
PATH="$TMP/bin:$PATH" BUNDLE_LOG="$TMP/bundle.log" THECORE_APP_DIR="$TMP/app" \
  bash "$ROOT/docker/entrypoint-sidekiq.sh" >/dev/null || rc=$?
assert_eq "$(cut -d' ' -f3- "$TMP/bundle.log")" "args=exec bin/jobs" \
  "entrypoint-sidekiq.sh (installer compose files not yet updated) runs bin/jobs too"

: >"$TMP/bundle.log"
rc=0
PATH="$TMP/bin:$PATH" BUNDLE_LOG="$TMP/bundle.log" THECORE_APP_DIR="$TMP/app" \
  bash "$ROOT/docker/healthcheck-jobs.sh" >/dev/null || rc=$?
assert_eq "$(cat "$TMP/bundle.log" | sed 's/ pid=[0-9]*//')" \
  "pwd=$TMP/app args=exec ruby /bin/thecore_container/healthcheck-jobs.rb" \
  "healthcheck-jobs.sh runs the Ruby check with the app's bundle"

: >"$TMP/bundle.log"
out=$(PATH="$TMP/bin:$PATH" BUNDLE_LOG="$TMP/bundle.log" THECORE_APP_DIR="$TMP/app" \
  DATABASE_URL="postgres://mytask:s3cr3t-pw@db:5432/mytask_imas?pool=5" \
  bash "$ROOT/docker/entrypoint-jobs.sh" 2>&1)
[[ "$out" != *"s3cr3t-pw"* ]] && ok "entrypoint-jobs.sh never prints DATABASE_URL's password" \
  || fail "entrypoint-jobs.sh printed DATABASE_URL's password: $out"
assert_eq "$out" "DATABASE_URL postgres://mytask:***@db:5432/mytask_imas?pool=5" \
  "entrypoint-jobs.sh prints DATABASE_URL with the password masked"

# Every entrypoint that prints DATABASE_URL masks it with the same sed as entrypoint-jobs.sh.
assert_eq "$(grep -n -E '(echo|printf).*\$\{?DATABASE_URL' docker/*.sh | grep -v -F "\$(sed -E 's#(://[^:/@]*):[^@]*@#\\1:***@#' <<<\"\$DATABASE_URL\")" || true)" "" \
  "no entrypoint echoes DATABASE_URL unmasked"

# A missing file prints grep's error, so it fails too.
assert_eq "$(grep -i -H sidekiq docker/entrypoint-jobs.sh docker/healthcheck-jobs.sh docker/healthcheck-jobs.rb 2>&1 || true)" "" \
  "the new entrypoint and healthcheck never mention Sidekiq"

copies=$(grep -E '^COPY docker/' Dockerfile.deploy | tr '\n' ' ')
[[ "$copies" == *"docker/healthcheck-jobs.sh"* && "$copies" == *"docker/healthcheck-jobs.rb"* ]] \
  && ok "Dockerfile.deploy copies the healthcheck into /bin/thecore_container" \
  || fail "Dockerfile.deploy copies the healthcheck — got: $copies"
grep -q 'chmod +x /bin/thecore_container/entrypoint\*.sh /bin/thecore_container/healthcheck-jobs.sh' Dockerfile.deploy \
  && ok "healthcheck-jobs.sh is executable in the image" || fail "healthcheck-jobs.sh is executable in the image"

# ── the compose file ──────────────────────────────────────────────────────────
echo "worker service (docker/docker-compose.yml)"
C=docker/docker-compose.yml

assert_eq "$(service_key $C worker entrypoint)" "/bin/thecore_container/entrypoint-jobs.sh" \
  "worker entrypoint is entrypoint-jobs.sh"
assert_eq "$(service_key $C worker test)" '"${DOCKER_HEALTHCHECK_TEST:-/bin/thecore_container/healthcheck-jobs.sh}"' \
  "worker healthcheck runs healthcheck-jobs.sh"
assert_eq "$(service_key $C worker start_period)" '"120s"' "worker healthcheck waits 120 s for the first heartbeat"
assert_eq "$(service_key $C worker timeout)" '"10s"' "worker healthcheck has 10 s (bundle exec + one query)"
# Solid Queue's shutdown_timeout is 5 s: the supervisor waits that long for its processes, the
# workers as long for running jobs, then they deregister and claimed jobs go back to the queue.
assert_eq "$(service_key $C worker stop_grace_period)" "30s" \
  "worker stop_grace_period (30 s) covers Solid Queue's 5 s shutdown_timeout twice over, plus deregistering"
assert_eq "$(service_key $C worker soft)" "65536" "worker keeps nofile soft 65536 (ADR 0001)"
assert_eq "$(service_key $C worker hard)" "1048576" "worker keeps nofile hard 1048576 (ADR 0001)"
assert_eq "$(service_key $C cache image)" "redis:7-bookworm" "cache stays until stage 2 (#30)"
grep -q '^  REDIS_URL: redis://cache$' $C && ok "REDIS_URL stays until stage 2 (#30)" || fail "REDIS_URL stays until stage 2 (#30)"
assert_eq "$(grep -i -n sidekiq $C 2>&1 || true)" "" "the compose file no longer mentions Sidekiq"

# ── summary ───────────────────────────────────────────────────────────────────
echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
