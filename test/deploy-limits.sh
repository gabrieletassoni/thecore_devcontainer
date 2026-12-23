#!/bin/bash
# Test suite for the deploy compose's optional limits and connection pools (GitHub #61, ADR 0011).
# Usage: bash test/deploy-limits.sh
# Needs the docker compose CLI (no daemon: only `docker compose config` runs). COMPOSE overrides it,
# e.g. COMPOSE=/path/to/docker-compose-2.12 for the version a Docker host runs.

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

COMPOSE="${COMPOSE:-docker compose}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# config [VAR=value ...]: the merged stack for an installation whose env file has those lines, as
# docker-deploy.sh reads it (--env-file for the compose file, env_file for the containers).
config() {
  { echo "COMPOSE_PROJECT_NAME=limits-test"; [[ $# -eq 0 ]] || printf '%s\n' "$@"; } > "$TMP/customer.env"
  # shellcheck disable=SC2086 # COMPOSE may be two words
  env -u DATABASE_POOL -u RAILS_MAX_THREADS -u WEB_CONCURRENCY SECRET_KEY_BASE=test IMAGE_TAG_BACKEND=img \
    CUSTOMER_ENV_FILE="$TMP/customer.env" \
    $COMPOSE -f docker/docker-compose.yml -f docker/docker-compose.net.yml --env-file "$TMP/customer.env" config --format json 2>/dev/null > "$TMP/config.json"
}

# of <service> <key> [<key>]: a value of the merged stack, empty when missing
of() {
  python3 -I -c 'import json,sys
v = json.load(open(sys.argv[1]))["services"]
for k in sys.argv[2:]: v = (v or {}).get(k)
print("" if v is None else v)' "$TMP/config.json" "$@"
}

pool() { of "$1" environment DATABASE_URL | sed -n 's/.*pool=//p'; }

echo "Limits"
config
for service in db backend worker; do
  assert_eq "$(of $service mem_limit)$(of $service cpus)" "" "$service: nothing set, no limit in the config"
done
config BACKEND_MEM_LIMIT=3g BACKEND_CPUS=2 WORKER_MEM_LIMIT=1g WORKER_CPUS=1.5 DB_MEM_LIMIT=512m DB_CPUS=0.5
assert_eq "$(of backend mem_limit) $(of backend cpus)" "3221225472 2" "backend"
assert_eq "$(of worker mem_limit) $(of worker cpus)" "1073741824 1.5" "worker"
assert_eq "$(of db mem_limit) $(of db cpus)" "536870912 0.5" "db"

echo "Pools"
config
assert_eq "$(pool backend)" 12 "backend: 5 threads + 7"
assert_eq "$(of backend environment DATABASE_POOL_OVER_THREADS)" 7 "backend: the entrypoint follows the threads"
assert_eq "$(pool worker)" 6 "worker: 6"
assert_eq "$(of backend environment WORKER_DATABASE_POOL)" 6 "the backend knows the worker's, to work out its own connections"
assert_eq "$(of worker environment DATABASE_POOL_OVER_THREADS)" "" "worker: not tied to Puma's threads"
config BACKEND_DATABASE_POOL=20 WORKER_DATABASE_POOL=8
assert_eq "$(pool backend) $(pool worker)" "20 8" "each has its own variable"
assert_eq "$(of backend environment DATABASE_POOL)" 20 "the entrypoint sees that the backend's is explicit"
config DATABASE_POOL=30
assert_eq "$(pool backend) $(pool worker)" "30 30" "DATABASE_POOL still sets both"
assert_eq "$(of backend environment WORKER_DATABASE_POOL)" 30 "the backend knows the worker's"
assert_eq "$(of backend environment DATABASE_POOL)" 30 "and counts as explicit"
config DATABASE_POOL=30 WORKER_DATABASE_POOL=8
assert_eq "$(pool backend) $(pool worker)" "30 8" "a service's own variable beats it"

echo "Puma"
config
assert_eq "$(of backend environment WEB_CONCURRENCY)" "" "WEB_CONCURRENCY isn't fixed by the compose"
config WEB_CONCURRENCY=3 RAILS_MAX_THREADS=8
assert_eq "$(of backend environment WEB_CONCURRENCY) $(of backend environment RAILS_MAX_THREADS)" "3 8" "the env file's values reach the backend"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
