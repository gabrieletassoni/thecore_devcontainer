#!/bin/bash
# Test suite for the backend's Puma sizing (docker/puma-workers.sh, sourced by docker/entrypoint.sh;
# GitHub #60 and #61, ADR 0011): workers from the container's cgroup limits, pool from the threads.
# Usage: bash test/puma-workers.sh
# Cgroup files, Gemfile.lock and the max_connections query are faked: no docker, no PostgreSQL.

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

assert_contains() {
  local haystack="$1" needle="$2" label="$3"
  if [[ "$haystack" == *"$needle"* ]]; then ok "$label"
  else fail "$label — expected to find '$needle' in: $haystack"; fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/app"

# The only thing sourcing runs through bundle is the max_connections query.
cat > "$TMP/bin/bundle" <<'SH'
#!/bin/bash
[[ "${FAKE_MAX_CONNECTIONS:-100}" == down ]] && { echo "could not connect" >&2; exit 1; }
echo "${FAKE_MAX_CONNECTIONS:-100}"
SH
chmod +x "$TMP/bin/bundle"

# limits <memory.max> <cpu.max>; "-" leaves the file out
limits() {
  rm -rf "$TMP/cgroup"; mkdir -p "$TMP/cgroup"
  [[ "$1" == - ]] || echo "$1" > "$TMP/cgroup/memory.max"
  [[ "$2" == - ]] || echo "$2" > "$TMP/cgroup/cpu.max"
}

auth_commons() { printf 'GEM\n  specs:\n    thecore_auth_commons (%s)\n      thecore_auth_commons (~> 3.0)\n' "$1" > "$TMP/app/Gemfile.lock"; }

# Sources the file as the entrypoint does (bash -e) and prints what the server would get.
# Usage: size [VAR=value ...]
size() {
  OUT=$(cd "$TMP/app" && env -u WEB_CONCURRENCY -u RAILS_MAX_THREADS -u DATABASE_POOL -u DATABASE_POOL_OVER_THREADS \
    PATH="$TMP/bin:$PATH" CGROUP_ROOT="$TMP/cgroup" DATABASE_URL="postgres://u:secret@db/app?pool=12" RAILS_MAX_THREADS=5 "$@" \
    bash -e -c '. "$0"; echo "WORKERS=${WEB_CONCURRENCY-unset}"; echo "URL=$DATABASE_URL"' "$ROOT/docker/puma-workers.sh" 2>&1) \
    || OUT="exit $? $OUT"
  WORKERS=$(sed -n 's/^WORKERS=//p' <<<"$OUT")
  URL=$(sed -n 's/^URL=//p' <<<"$OUT")
  LOG=$(grep '^Puma' <<<"$OUT" || true)
}

GB=$((1024 * 1024 * 1024))
auth_commons 3.19.0

echo "WEB_CONCURRENCY set by the installation"
limits $((3 * GB)) "200000 100000"
size WEB_CONCURRENCY=4
assert_eq "$WORKERS" 4 "used as it is"
assert_contains "$LOG" "WEB_CONCURRENCY" "the log says so"
size WEB_CONCURRENCY=1
assert_eq "$WORKERS" 1 "even 1"
size WEB_CONCURRENCY=
assert_eq "$WORKERS" 2 "empty counts as not set"

echo "No usable limits: one process, as before"
for case in "max|200000 100000|memory" "$((3 * GB))|max 100000|CPU" "max|max 100000|memory" "-|-|memory" "$((3 * GB))|-|CPU" "junk|200000 100000|memory" "$((3 * GB))|junk|CPU"; do
  IFS='|' read -r memory cpu word <<<"$case"
  limits "$memory" "$cpu"; size
  assert_eq "$WORKERS" unset "memory.max '$memory', cpu.max '$cpu'"
  assert_contains "$LOG" "$word" "  the log names the missing $word limit"
done

echo "The smallest of memory, CPU and connections"
limits $((3 * GB)) "200000 100000"; size
assert_eq "$WORKERS" 2 "3 GB and 2 CPUs (research note): 2"
assert_contains "$LOG" "2 workers" "the log says the result"
assert_contains "$LOG" "CPU" "and that CPU decided"
limits $((1090 * 1024 * 1024)) "400000 100000"; size
assert_eq "$WORKERS" 2 "1,090 MB and 4 CPUs (research note): 2"
assert_contains "$LOG" "memory" "memory decided"
limits $((16 * GB)) "1600000 100000"; size
assert_eq "$WORKERS" 5 "16 GB and 16 CPUs with 100 connections: 5"
assert_contains "$LOG" "connections" "connections decided"
size FAKE_MAX_CONNECTIONS=200
assert_eq "$WORKERS" 13 "with the server's real max_connections, 200: 13"
size DATABASE_URL="postgres://u:secret@db/app?pool=30"
assert_eq "$WORKERS" 2 "a larger pool counts as it is: 100 connections hold 2 processes of 30"
size FAKE_MAX_CONNECTIONS=200 DATABASE_URL="postgres://u:secret@db/app?pool=30" WORKER_DATABASE_POOL=30
assert_eq "$WORKERS" 2 "and so does the worker's: 200 less 13 less 4 processes of 30 hold 2"
limits $((3 * GB)) "250000 100000"; size
assert_eq "$WORKERS" 2 "2.5 CPUs: 2"

echo "Never less than one, and one means no cluster"
limits $((512 * 1024 * 1024)) "400000 100000"; size
assert_eq "$WORKERS" unset "512 MB: one process, WEB_CONCURRENCY unset"
limits $((200 * 1024 * 1024)) "50000 100000"; size
assert_eq "$WORKERS" unset "200 MB and half a CPU"
limits $((3 * GB)) "200000 100000"; size FAKE_MAX_CONNECTIONS=20
assert_eq "$WORKERS" unset "20 connections"
size FAKE_MAX_CONNECTIONS=down
assert_eq "$WORKERS" unset "max_connections can't be read: one process, and the boot goes on"
size RAILS_MAX_THREADS=junk
assert_eq "$WORKERS" unset "RAILS_MAX_THREADS isn't a number: one process"

size RAILS_MAX_THREADS=08 DATABASE_POOL_OVER_THREADS=7
assert_eq "$WORKERS" unset "RAILS_MAX_THREADS=08: one process, the boot goes on"

echo "thecore_auth_commons before 3.19.0 counts failed logins per process"
for version in 3.18.0 3.9.9 3.19.0.rc1; do
  auth_commons $version; size
  assert_eq "$WORKERS" unset "$version: one process"
  assert_contains "$LOG" "thecore_auth_commons" "  the log says why"
done
auth_commons 3.20.1; size; assert_eq "$WORKERS" 2 "3.20.1: computed"
rm "$TMP/app/Gemfile.lock"; size; assert_eq "$WORKERS" unset "unknown version: one process"
auth_commons 3.19.0

echo "One log line, no password"
limits $((3 * GB)) "200000 100000"; size
assert_eq "$(grep -c '^Puma' <<<"$OUT")" 1 "one line"
assert_eq "$(grep -c secret <<<"$LOG" || true)" 0 "without the DATABASE_URL"

echo "Pool = threads + DATABASE_POOL_OVER_THREADS, only where the compose asks for it"
size DATABASE_POOL_OVER_THREADS=7
assert_eq "$URL" "postgres://u:secret@db/app?pool=12" "5 threads: 12"
size DATABASE_POOL_OVER_THREADS=7 RAILS_MAX_THREADS=10
assert_eq "$URL" "postgres://u:secret@db/app?pool=17" "10 threads: 17"
size DATABASE_POOL_OVER_THREADS=7 RAILS_MAX_THREADS=10 DATABASE_URL="postgres://u:secret@db/app?sslmode=off&pool=12&x=1"
assert_eq "$URL" "postgres://u:secret@db/app?sslmode=off&pool=17&x=1" "other parameters stay"
size DATABASE_POOL_OVER_THREADS=7 DATABASE_POOL=30 DATABASE_URL="postgres://u:secret@db/app?pool=30"
assert_eq "$URL" "postgres://u:secret@db/app?pool=30" "an explicit DATABASE_POOL wins"
size RAILS_MAX_THREADS=10 DATABASE_URL="postgres://u:secret@db/app?pool=30"
assert_eq "$URL" "postgres://u:secret@db/app?pool=30" "a compose that doesn't ask (the Installer's): untouched"

echo "The entrypoint and the image"
entrypoint=$(cat docker/entrypoint.sh)
assert_contains "$entrypoint" "puma-workers.sh" "entrypoint.sh sources it"
if awk '/puma-workers.sh/{seen=1} /rails s /{exit !seen}' docker/entrypoint.sh \
  && awk '/db:migrate/{seen=1} /puma-workers.sh/{exit !seen}' docker/entrypoint.sh; then ok "after the database is up, before the server"
else fail "after the database is up, before the server"; fi
assert_contains "$(cat Dockerfile.deploy)" "docker/puma-workers.sh" "the image has it"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
