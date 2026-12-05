#!/bin/bash
# Test suite for the deploy stack's state services: PostgreSQL is the only one (GitHub #30, thecore
# ADR 0017 stage 2: Solid Queue and Solid Cable live in the app's database, Redis leaves). Before
# that, the cache service ran Redis 7 in place of KeyDB (GitHub #24, ADR 0007).
# Usage: bash test/state-services.sh
# Reads the repository files; `docker compose config` (the CLI only, no daemon) also checks the
# compose files as the deploy merges them, and is skipped when the CLI is missing.

set -euo pipefail
cd "$(dirname "$0")/.."

PASS=0; FAIL=0

ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

assert_eq() {
  local actual="$1" expected="$2" label="$3"
  if [[ "$actual" == "$expected" ]]; then ok "$label"
  else fail "$label — expected: '$expected', got: '$actual'"; fi
}

# Prints the names of the top-level services of a compose file, one per line, sorted.
services_of() {
  awk '
    /^services:/ { inside = 1; next }
    inside && /^[^ #]/ { inside = 0 }
    inside && /^  [A-Za-z0-9_-]+:/ { name = $1; sub(/:$/, "", name); print name }
  ' "$1" | sort | tr '\n' ' ' | sed 's/ $//'
}

C=docker/docker-compose.yml
N=docker/docker-compose.net.yml

# ── the stack is db, backend, worker: no cache ────────────────────────────────
echo "Services (docker/docker-compose.yml, docker/docker-compose.net.yml)"

assert_eq "$(services_of $C)" "backend db worker" "the deploy compose runs db, backend and worker only"
assert_eq "$(services_of $N)" "backend db proxy worker" "the network overlay adds only the proxy"

# A Labs stack runs with PostgreSQL as its only state service: no Redis server, no REDIS_URL, nothing
# waits on a cache. Sidekiq is gone too (GitHub #29).
for f in $C $N; do
  assert_eq "$(grep -n -i -E 'redis|keydb|cache' $f || true)" "" "$f names no cache, Redis or REDIS_URL"
done
assert_eq "$(grep -n -E '^\s+image:' $C | grep -v -E 'postgres:|IMAGE_TAG_BACKEND' || true)" "" \
  "the only images are postgres and the app's"

# ── the files the deploy and the images ship ──────────────────────────────────
echo "Nothing shipped starts or points at Redis"

# docker/ is copied into the images (/etc/thecore/docker) and rsynced by docker-deploy.sh; scripts/
# becomes /usr/bin. Outside a git checkout the search can't run, which must fail rather than pass.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  mentions=$(git grep -n -i --untracked -E 'redis' -- docker scripts bin 'Dockerfile.*' .github .devcontainer \
    ':!.devcontainer/library-scripts' || true)
  assert_eq "$mentions" "" "docker/, scripts/, bin/, Dockerfiles, CI and the devcontainer don't mention Redis"
  # This suite names it on purpose, and ADRs record what was replaced.
  mentions=$(git grep -n -i --untracked keydb -- . ':!test/state-services.sh' ':!docs/adr' ':!submodules' || true)
  assert_eq "$mentions" "" "no file outside the ADRs mentions KeyDB"
else
  fail "no file mentions Redis or KeyDB — not a git checkout, cannot search"
fi

# ── as docker-deploy.sh merges them ───────────────────────────────────────────
echo "docker compose config (the deploy's -f docker-compose.yml -f docker-compose.net.yml)"

if docker compose version >/dev/null 2>&1; then
  export SECRET_KEY_BASE=test IMAGE_TAG_BACKEND=example/backend:test COMPOSE_PROJECT_NAME=state-services-test
  rc=0; merged=$(docker compose -f $C -f $N config 2>/dev/null) || rc=$?
  assert_eq "$rc" "0" "the merged compose is valid"
  assert_eq "$(docker compose -f $C -f $N config --services 2>/dev/null | sort | tr '\n' ' ' | sed 's/ $//')" \
    "backend db proxy worker" "the merged stack runs proxy, db, backend and worker"
  assert_eq "$(grep -n -i -E 'redis|cache' <<<"$merged" || true)" "" "the merged config has no cache and no REDIS_URL"
  grep -q 'DATABASE_URL: postgres://postgres:postgres@db/postgres?pool=30' <<<"$merged" \
    && ok "DATABASE_URL keeps pool=30 (room for Solid Cable's connections)" \
    || fail "DATABASE_URL keeps pool=30"
else
  echo "  skipped: no docker compose CLI"
fi

# ── summary ───────────────────────────────────────────────────────────────────
echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
