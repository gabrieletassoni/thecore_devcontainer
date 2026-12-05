#!/bin/bash
# Test suite for bin/check-ci-versions: the compose images and the Ruby of Dockerfile.common must
# equal the ATOM CI line's ci/versions.yml (atom-ci/v3, thecore ADR 0011).
# Usage: bash test/ci-versions-drift.sh
# Runs on fixture trees with a local versions file: no network, no docker.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/versions.yml" <<'YAML'
variables:
  ATOM_CI_POSTGRES_IMAGE: "postgres:15-bookworm"
  ATOM_CI_RUBY_VERSION: "3.3.14"
  ATOM_CI_JOB_IMAGE: "gabrieletassoni/vscode-devcontainers-thecore:3"
  ATOM_CI_RUBOCOP_VERSION: "1.93.0"
YAML

# A tree shaped like this repository: deploy compose, devcontainer compose, Dockerfile.common.
make_tree() {
  local dir="$WORK/$1"
  mkdir -p "$dir/docker" "$dir/.devcontainer"
  # Anchors and aliases, as the real deploy compose shares its environment block.
  cat > "$dir/docker/docker-compose.yml" <<'YAML'
x-env: &env
  LANG: ${LANG}
services:
  db:
    image: postgres:15-bookworm
  backend:
    image: ${IMAGE_TAG_BACKEND}
    environment: *env
YAML
  cat > "$dir/docker/docker-compose.net.yml" <<'YAML'
services:
  port-forward:
    image: marcnuri/port-forward:latest
YAML
  cat > "$dir/.devcontainer/docker-compose.yml" <<'YAML'
services:
  app:
    build:
      context: ..
YAML
  printf 'ARG X\nFROM ruby:3.3.14-bookworm\n' > "$dir/Dockerfile.common"
  echo "$dir"
}

# Runs the check on a tree; sets OUT and RC.
run_check() {
  RC=0
  OUT=$(bin/check-ci-versions --root "$1" --versions "$WORK/versions.yml" 2>&1) || RC=$?
}

expect_pass() {
  if [[ $RC -eq 0 ]]; then ok "$1"; else fail "$1 — exit $RC: $OUT"; fi
}

expect_drift() {
  local label="$1"; shift
  if [[ $RC -ne 1 ]]; then fail "$label — expected exit 1, got $RC: $OUT"; return; fi
  local needle
  for needle in "$@"; do
    if [[ "$OUT" != *"$needle"* ]]; then fail "$label — output lacks '$needle': $OUT"; return; fi
  done
  ok "$label"
}

echo "Aligned tree"
tree=$(make_tree aligned)
run_check "$tree"
expect_pass "images and Ruby equal to versions.yml pass"

echo "PostgreSQL drift"
tree=$(make_tree pg-drift)
sed -i 's/postgres:15-bookworm/postgres:16-bookworm/' "$tree/docker/docker-compose.yml"
run_check "$tree"
expect_drift "a different postgres image fails naming service and both versions" \
  "docker/docker-compose.yml" "db" "postgres:16-bookworm" "postgres:15-bookworm" "ATOM_CI_POSTGRES_IMAGE"

echo "Ruby drift"
tree=$(make_tree ruby-drift)
sed -i 's/ruby:3.3.14-bookworm/ruby:3.3.10-bookworm/' "$tree/Dockerfile.common"
run_check "$tree"
expect_drift "a different Ruby in Dockerfile.common fails naming both versions" \
  "Dockerfile.common" "3.3.10" "3.3.14" "ATOM_CI_RUBY_VERSION"

echo "Services the line doesn't pin"
tree=$(make_tree unpinned)
cat >> "$tree/.devcontainer/docker-compose.yml" <<'YAML'
  selenium:
    image: selenium/standalone-chromium:latest
  ldap:
    image: osixia/openldap:1.5.0
YAML
run_check "$tree"
expect_pass "selenium, ldap, port-forward and \${VARIABLE} images are ignored"

echo "Drift in the devcontainer's own compose"
tree=$(make_tree devcontainer-drift)
cat >> "$tree/.devcontainer/docker-compose.yml" <<'YAML'
  db:
    image: postgres:14
YAML
run_check "$tree"
expect_drift "a pinned image under .devcontainer/ is checked too" \
  ".devcontainer/docker-compose.yml" "db" "postgres:14" "postgres:15-bookworm"

echo "Unreadable versions.yml"
tree=$(make_tree no-versions)
RC=0
OUT=$(bin/check-ci-versions --root "$tree" --versions "$WORK/missing.yml" 2>&1) || RC=$?
if [[ $RC -eq 2 && "$OUT" == *"missing.yml"* ]]; then ok "a missing versions.yml exits 2 naming it"
else fail "a missing versions.yml exits 2 naming it — exit $RC: $OUT"; fi

# ── summary ───────────────────────────────────────────────────────────────────
echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
