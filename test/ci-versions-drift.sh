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
  ATOM_CI_TRIVY_VERSION: "0.75.0"
  ATOM_CI_TRIVY_IMAGE: "aquasec/trivy:0.75.0@sha256:af6acf9a6b85dfe389a1941505c0ce9efef52a4719635e1a962f022a3d855daa"
YAML
# The line before it pinned Trivy: its Trivy keys are absent.
grep -v TRIVY "$WORK/versions.yml" > "$WORK/versions-no-trivy.yml"

# A tree shaped like this repository: deploy compose, devcontainer compose, both base Dockerfiles.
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
  # The Workspace template's compose, with the renderer's placeholders (spec #75).
  mkdir -p "$dir/workspace-template/generated/.devcontainer"
  cat > "$dir/workspace-template/generated/.devcontainer/docker-compose.yml" <<'YAML'
name: {{WORKSPACE_NAME}}
services:
  app:
    build:
      args:
        DEV_IMAGE: ${THECORE_DEV_IMAGE:-gabrieletassoni/vscode-devcontainers-thecore:{{THECORE_MAJOR}}}
  db:
    image: postgres:15-bookworm
YAML
  printf 'ARG X\nFROM ruby:3.3.14-bookworm\n' > "$dir/Dockerfile.common"
  printf '# the slim base\nFROM ruby:3.3.14-slim-bookworm\n' > "$dir/Dockerfile.runtime"
  # The nightly Trivy gate: the action installs the Trivy release given as `version`.
  mkdir -p "$dir/.github/workflows"
  cat > "$dir/.github/workflows/trivy.yml" <<'YAML'
jobs:
  scan:
    steps:
      - name: Scan
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          version: v0.75.0
          image-ref: gabrieletassoni/thecore:3
      - name: Gate
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          version: v0.75.0
          skip-setup-trivy: true
YAML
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

echo "ATOM_CI_VERSIONS_FILE, the variable scripts/image-sbom.sh reads, works like --versions"
RC=0
OUT=$(ATOM_CI_VERSIONS_FILE="$WORK/versions.yml" bin/check-ci-versions --root "$tree" 2>&1) || RC=$?
expect_drift "the line's versions come from ATOM_CI_VERSIONS_FILE when set" "$WORK/versions.yml" "postgres:16-bookworm"

echo "Workspace template's Postgres"
tree=$(make_tree template-drift)
sed -i 's/postgres:15-bookworm/postgres:16-bookworm/' "$tree/workspace-template/generated/.devcontainer/docker-compose.yml"
run_check "$tree"
expect_drift "a different postgres image in the Workspace template fails naming file, service and both versions" \
  "workspace-template/generated/.devcontainer/docker-compose.yml" "db" "postgres:16-bookworm" "postgres:15-bookworm"
tree=$(make_tree template-variable)
sed -i 's/image: postgres:15-bookworm/image: ${PG_IMAGE:-postgres:16}/' "$tree/workspace-template/generated/.devcontainer/docker-compose.yml"
run_check "$tree"
expect_drift "a Workspace template db image from a variable fails (it would escape the check)" \
  "workspace-template/generated/.devcontainer/docker-compose.yml" "ATOM_CI_POSTGRES_IMAGE"
tree=$(make_tree template-no-db)
sed -i '/^  db:/,$d' "$tree/workspace-template/generated/.devcontainer/docker-compose.yml"
run_check "$tree"
expect_drift "a Workspace template without db fails" \
  "workspace-template/generated/.devcontainer/docker-compose.yml" "service db"

echo "Ruby drift"
tree=$(make_tree ruby-drift)
sed -i 's/ruby:3.3.14-bookworm/ruby:3.3.10-bookworm/' "$tree/Dockerfile.common"
run_check "$tree"
expect_drift "a different Ruby in Dockerfile.common fails naming both versions" \
  "Dockerfile.common" "3.3.10" "3.3.14" "ATOM_CI_RUBY_VERSION"

echo "Ruby drift in the runtime base"
tree=$(make_tree runtime-drift)
sed -i 's/ruby:3.3.14-slim-bookworm/ruby:3.3.12-slim-bookworm/' "$tree/Dockerfile.runtime"
run_check "$tree"
expect_drift "a different Ruby in Dockerfile.runtime fails naming both versions" \
  "Dockerfile.runtime" "3.3.12" "3.3.14" "ATOM_CI_RUBY_VERSION"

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

echo "Drift in a GitLab CI file"
tree=$(make_tree gitlab-ci)
mkdir -p "$tree/forge-acceptance"
cat > "$tree/forge-acceptance/gitlab-ci.yml" <<'YAML'
stages: [acceptance]
.base:
  image: $DEV_IMAGE
acceptance:
  extends: .base
  services:
    - name: postgres:15-bookworm
      alias: db
    - redis:7
YAML
run_check "$tree"
expect_pass "a GitLab CI file whose service is the pinned image passes, others ignored"
sed -i 's/postgres:15-bookworm/postgres:14-bookworm/' "$tree/forge-acceptance/gitlab-ci.yml"
run_check "$tree"
expect_drift "a GitLab CI service on another postgres fails naming file, job and both versions" \
  "forge-acceptance/gitlab-ci.yml" "acceptance" "postgres:14-bookworm" "postgres:15-bookworm"

echo "Trivy drift in a workflow"
tree=$(make_tree trivy-drift)
sed -i '0,/version: v0.75.0/s//version: v0.74.0/' "$tree/.github/workflows/trivy.yml"
run_check "$tree"
expect_drift "a trivy-action step on another Trivy fails naming file, step and both versions" \
  ".github/workflows/trivy.yml" "Scan" "v0.74.0" "0.75.0" "ATOM_CI_TRIVY_VERSION"

echo "Trivy action without a version"
tree=$(make_tree trivy-unset)
sed -i '0,/version: v0.75.0/{/version: v0.75.0/d}' "$tree/.github/workflows/trivy.yml"
run_check "$tree"
expect_drift "a trivy-action step that installs Trivy without a version fails (the action's default moves)" \
  ".github/workflows/trivy.yml" "Scan" "ATOM_CI_TRIVY_VERSION"

echo "Trivy image by tag only"
tree=$(make_tree trivy-image)
cat >> "$tree/.devcontainer/docker-compose.yml" <<'YAML'
  trivy:
    image: aquasec/trivy:0.75.0
YAML
run_check "$tree"
expect_drift "an aquasec/trivy image without the pinned digest fails" \
  ".devcontainer/docker-compose.yml" "trivy" "aquasec/trivy:0.75.0" "ATOM_CI_TRIVY_IMAGE"

echo "Trivy image by the pinned digest"
tree=$(make_tree trivy-image-pinned)
cat >> "$tree/.devcontainer/docker-compose.yml" <<'YAML'
  trivy:
    image: aquasec/trivy:0.75.0@sha256:af6acf9a6b85dfe389a1941505c0ce9efef52a4719635e1a962f022a3d855daa
YAML
run_check "$tree"
expect_pass "the aquasec/trivy image pinned by the line's digest passes"

echo "Line without a Trivy pin"
tree=$(make_tree trivy-not-pinned)
sed -i 's/version: v0.75.0/version: v0.74.0/' "$tree/.github/workflows/trivy.yml"
RC=0
OUT=$(bin/check-ci-versions --root "$tree" --versions "$WORK/versions-no-trivy.yml" 2>&1) || RC=$?
expect_pass "Trivy is not checked while the line pins none"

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
