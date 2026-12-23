#!/bin/bash
# Test suite for the deploy's memory check on a shared Docker host (docker/memory-budget.sh, called by
# scripts/docker-deploy.sh before each `compose up`; GitHub #62, ADR 0011).
# Usage: bash test/memory-budget.sh
# docker is mocked: running containers, the host's memory and the stack's `compose config`.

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

assert_not_contains() {
  local haystack="$1" needle="$2" label="$3"
  if [[ "$haystack" != *"$needle"* ]]; then ok "$label"
  else fail "$label — found '$needle' in: $haystack"; fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

# $TMP/running: "<project> <name> <memory bytes>" per running container ("-" = started by hand).
# $TMP/compose.yml: what `docker compose config` prints for the stack being deployed.
cat > "$TMP/bin/docker" <<'SH'
#!/bin/bash
echo "docker $*" >> "$MOCK/calls"
case "$1" in
  info) [[ -f "$MOCK/memory" ]] && cat "$MOCK/memory" || exit 1 ;;
  ps) awk '{print NR}' "$MOCK/running" ;;
  inspect) awk '{ if ($1 == "-") $1 = ""; print $1 "|/" $2 "|" $3 }' "$MOCK/running" ;;
  compose) [[ -f "$MOCK/compose.yml" ]] && cat "$MOCK/compose.yml" || exit 1 ;;
esac
SH
chmod +x "$TMP/bin/docker"
echo "COMPOSE_PROJECT_NAME=Shop" > "$TMP/customer.env"

MB=1048576
# stack <backend MB> <worker MB> <db MB>; 0 = no limit
stack() {
  { echo "name: shop"; echo "services:"
    local name mb
    for name in backend worker db; do
      mb=$1; shift
      printf '  %s:\n    environment:\n      A: b\n' $name
      [[ $mb == 0 ]] || printf '    mem_limit: "%s"\n' $((mb * MB))
    done
    echo "networks:"; echo "  internal: {}"; } > "$TMP/compose.yml"
}
running() { : > "$TMP/running"; local c; for c in "$@"; do read -r p n m <<<"$c"; echo "$p $n $((m * MB))" >> "$TMP/running"; done; }

check() {
  : > "$TMP/calls"; RC=0
  OUT=$(env "$@" PATH="$TMP/bin:$PATH" MOCK="$TMP" bash "$ROOT/docker/memory-budget.sh" "$TMP/customer.env" 2>&1) || RC=$?
}

echo $((16000 * MB)) > "$TMP/memory"

echo "A host where everything fits"
stack 3000 1000 2000
running "erp erp-backend-1 4000" "shop shop-backend-1 9000"
check
assert_eq "$RC" 0 "exit 0"
assert_contains "$OUT" "11024 MB of 16000 MB" "the other stack, this one counted once with its new limits, and the reserve"
assert_not_contains "$OUT" "WARNING" "no warning"

echo "A full host"
running "erp erp-backend-1 9000" "erp erp-worker-1 2000"
check
assert_eq "$RC" 0 "the deploy goes on"
assert_contains "$OUT" "WARNING" "it warns"
assert_contains "$OUT" "18024 MB" "with the total"
assert_contains "$OUT" "16000 MB" "and the host's memory"
assert_contains "$OUT" "6000 MB this stack, 11000 MB the others, 1024 MB for the system" "and what it is made of"
check HOST_MEMORY_RESERVE_MB=4000
assert_contains "$OUT" "4000 MB for the system" "the reserve can be changed"
echo "HOST_MEMORY_RESERVE_MB=3000" >> "$TMP/customer.env"
check
assert_contains "$OUT" "3000 MB for the system" "from the installation's env file too"
sed -i '/HOST_MEMORY_RESERVE_MB/d' "$TMP/customer.env"
if grep -vE '^docker (info|ps|inspect|compose .*config)' "$TMP/calls"; then fail "it only reads: no other stack is changed"
else ok "it only reads: no other stack is changed"; fi

check HOST_MEMORY_RESERVE_MB=1g
assert_contains "$OUT" "1024 MB for the system" "a reserve that isn't a number of MB: the default"

echo "A project whose name is only digits, which Compose quotes"
running "123 123-backend-1 9000"
sed -i 's/^name: .*/name: "123"/' "$TMP/compose.yml"
check
assert_contains "$OUT" ", 0 MB the others" "counted once"
running "erp erp-backend-1 9000" "erp erp-worker-1 2000"

echo "Containers without a limit"
stack 3000 0 0
running "erp erp-backend-1 0" "- mssql 0" "erp erp-db-1 500" "shop shop-db-1 0"
check
assert_contains "$OUT" "Not counted, no memory limit: erp-backend-1, mssql, worker (this stack), db (this stack)" "are listed as not counted"
assert_contains "$OUT" "4524 MB of 16000 MB" "the others are added up"

echo "No limits anywhere (Labs)"
stack 0 0 0
running "erp erp-backend-1 0"
check
assert_eq "$RC" 0 "exit 0"
assert_not_contains "$OUT" "WARNING" "no warning"

echo "Whatever fails, the deploy goes on"
rm "$TMP/compose.yml"; check
assert_eq "$RC" 0 "compose config fails"; assert_contains "$OUT" "not checked" "and it says so"
stack 1000 0 0; rm "$TMP/memory"; check
assert_eq "$RC" 0 "docker info fails"; assert_contains "$OUT" "not checked" "and it says so"

echo "docker-deploy.sh"
DEPLOY_DIR="$TMP/app"
mkdir -p "$DEPLOY_DIR/vendor/deploytargets/provider"
echo "1.2.3" > "$DEPLOY_DIR/version"
echo "ssh://host.example.com:22" > "$DEPLOY_DIR/vendor/deploytargets/provider/docker_host"
echo "COMPOSE_PROJECT_NAME=one" > "$DEPLOY_DIR/vendor/deploytargets/provider/one.env"
deploy_out=$(cd "$DEPLOY_DIR" && DRY_RUN=1 CI_REGISTRY_IMAGE=registry/app bash "$ROOT/scripts/docker-deploy.sh" 2>&1)
assert_contains "$deploy_out" "docker/memory-budget.sh" "copies the script to the host"
if awk '/set -a; \. /{secrets=1} /memory-budget.sh provider\/one.env \|\| true/{if(!secrets) exit 1; seen=1} /up -d --remove-orphans/{exit !seen}' <<<"$deploy_out"; then
  ok "runs it with the stack's variables, before compose up, never stopping the deploy"
else fail "runs it with the stack's variables, before compose up, never stopping the deploy"; fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
