#!/bin/bash
# Test suite for docker-deploy.sh's disk cleanup on a shared Docker host (GitHub issue #34).
# A deploy may only prune dangling images: never containers, which on a shared host
# (Labs) include the Created worker/proxy of another installation's overlapping deploy.
# Usage: bash test/deploy-image-prune.sh
# Runs docker-deploy.sh with DRY_RUN=1: no ssh, rsync or docker is called.

set -euo pipefail
cd "$(dirname "$0")/.."

PASS=0; FAIL=0

ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

assert_contains() {
  local haystack="$1" needle="$2" label="$3"
  if [[ "$haystack" == *"$needle"* ]]; then ok "$label"
  else fail "$label — expected to find: $needle"; fi
}

assert_not_matches() {
  local haystack="$1" regex="$2" label="$3"
  if ! grep -Eq "$regex" <<< "$haystack"; then ok "$label"
  else fail "$label — matched: $(grep -E "$regex" <<< "$haystack" | head -1)"; fi
}

MOCK_DIR=$(mktemp -d)
trap 'rm -rf "$MOCK_DIR"' EXIT

DEPLOY_DIR="$MOCK_DIR/app"
mkdir -p "$DEPLOY_DIR/vendor/deploytargets/provider"
echo "1.2.3" > "$DEPLOY_DIR/version"
echo "ssh://host.example.com:22" > "$DEPLOY_DIR/vendor/deploytargets/provider/docker_host"
echo "COMPOSE_PROJECT_NAME=one" > "$DEPLOY_DIR/vendor/deploytargets/provider/one.env"
echo "COMPOSE_PROJECT_NAME=two" > "$DEPLOY_DIR/vendor/deploytargets/provider/two.env"

deploy_out=$(cd "$DEPLOY_DIR" && DRY_RUN=1 CI_REGISTRY_IMAGE=registry/app bash "$OLDPWD/scripts/docker-deploy.sh" 2>&1) || {
  echo "docker-deploy.sh failed:"; echo "$deploy_out"; exit 1; }

echo "docker-deploy.sh: never removes containers on the shared host"
assert_not_matches "$deploy_out" 'docker +system +prune' "no docker system prune (it removes stopped and Created containers)"
assert_not_matches "$deploy_out" 'docker +container +prune' "no docker container prune"
assert_not_matches "$deploy_out" 'docker +(container +)?rm( |$)' "no docker rm / docker container rm"
assert_not_matches "$deploy_out" 'image +prune.*(-a|--all)' "the image prune keeps images still tagged (no -a/--all)"

echo "docker-deploy.sh: still reclaims disk from old images after each compose up"
assert_contains "$deploy_out" "docker image prune -f" "dangling images are pruned"
up_then_prune=$(grep -cE 'docker image prune -f' <<< "$deploy_out" || true)
if [[ "$up_then_prune" -eq 2 ]]; then ok "once per customer (2 customers)"
else fail "once per customer — found $up_then_prune"; fi
if awk '/up -d --remove-orphans/{up=1} /docker image prune -f/{if(!up) exit 1; up=0} END{}' <<< "$deploy_out"; then
  ok "each prune runs after that customer's compose up"
else
  fail "each prune runs after that customer's compose up"
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
