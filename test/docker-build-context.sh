#!/bin/bash
# Test suite for scripts/docker-build.sh build context and scripts/image-forbidden-paths.sh (#27)
# Usage: bash test/docker-build-context.sh
# The first part mocks docker; the last part builds a real fixture image and
# is skipped when no docker daemon is reachable (plain or via sudo -n).

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# A backend checkout with local files that must never reach an image.
make_project() {
  local dir="$1"
  mkdir -p "$dir/app/models" "$dir/vendor/external/spot-x" "$dir/vendor/submodules/gem_a" \
    "$dir/vendor/custombuilds/x" "$dir/log" "$dir/tmp/cache" "$dir/config"
  echo "class A; end" > "$dir/app/models/a.rb"
  echo "x" > "$dir/config/application.rb"
  echo "x" > "$dir/vendor/external/spot-x/compose.yml"
  echo "x" > "$dir/vendor/external/spot-x/.env"
  echo "x" > "$dir/vendor/submodules/gem_a/a.gemspec"
  echo "x" > "$dir/vendor/custombuilds/x/patch.rb"
  echo "x" > "$dir/.env"
  echo "x" > "$dir/.env.labs"
  echo "x" > "$dir/config/.env.local"
  echo "x" > "$dir/log/development.log"
  touch "$dir/log/.keep" "$dir/tmp/.keep"
}

# The image SBOM step after the push (#26, covered by test/image-sbom.sh): Trivy runs are answered
# with a minimal CycloneDX BOM (the SBOM run) or an empty scan, shaped as the real Trivy's.
cat > "$WORK/fake-trivy" << 'EOF'
#!/bin/bash
ref="${*: -1}"
case "$*" in
  *"--format cyclonedx"*) printf '{"bomFormat":"CycloneDX","specVersion":"1.7","metadata":{"component":{"properties":[{"name":"aquasecurity:trivy:RepoDigest","value":"%s@sha256:%064d"}]}},"components":[]}\n' "${ref%:*}" 0 ;;
  *) printf '{"SchemaVersion":2,"ArtifactName":"%s","Results":[]}\n' "$ref" ;;
esac
EOF
chmod +x "$WORK/fake-trivy"
export FAKE_TRIVY=$WORK/fake-trivy
export ATOM_CI_TRIVY_IMAGE="aquasec/trivy:0.75.0@sha256:af6acf9a6b85dfe389a1941505c0ce9efef52a4719635e1a962f022a3d855daa"

# ── mocked docker ─────────────────────────────────────────────────────────────
MOCK=$WORK/mock; mkdir -p "$MOCK"
cat > "$MOCK/docker" << 'EOF'
#!/bin/bash
echo "$*" >> "$DOCKER_LOG"
case "$1" in
  build)
    if [ -f .dockerignore ]; then cp .dockerignore "$SEEN_IGNORE"; else rm -f "$SEEN_IGNORE"; fi ;;
  create) echo cid123 ;;
  export)
    root=$(mktemp -d)
    for p in $MOCK_EXPORT_LISTING; do mkdir -p "$root/$(dirname "$p")"; touch "$root/$p"; done
    (cd "$root" && tar -cf - .)
    rm -rf "$root" ;;
  run) exec "$FAKE_TRIVY" "$@" ;;
esac
exit 0
EOF
chmod +x "$MOCK/docker"

run_build() {  # project_dir -> rc
  local rc=0
  (
    cd "$1"
    PATH="$MOCK:$PATH" CI_PROJECT_DIR="$1" IMAGE_TAG_BACKEND=reg/app/backend:1.0.0 \
      CI_REGISTRY=reg CI_REGISTRY_USER=u CI_REGISTRY_PASSWORD=p CI_REGISTRY_IMAGE=reg/app \
      bash "$REPO/scripts/docker-build.sh" /etc/thecore/docker/Dockerfile 1.0.0
  ) > "$WORK/out.log" 2>&1 || rc=$?
  return $rc
}

export DOCKER_LOG=$WORK/docker.log SEEN_IGNORE=$WORK/seen-ignore
CLEAN_LISTING="app/config/application.rb app/app/models/a.rb app/vendor/bundle/ruby/3.3.0/gems/g/.env.example usr/bin/ruby"
echo "=== scripts/docker-build.sh: default .dockerignore ==="

P1=$WORK/p1; make_project "$P1"
rm -f "$DOCKER_LOG"; export MOCK_EXPORT_LISTING=$CLEAN_LISTING
rc=0; run_build "$P1" || rc=$?
if [ "$rc" -eq 0 ]; then ok "build without .dockerignore succeeds"; else fail "build without .dockerignore failed ($rc): $(cat "$WORK/out.log")"; fi
if [ -f "$SEEN_IGNORE" ]; then
  ok "a default .dockerignore is in place during the build"
  for pat in .git vendor/external vendor/submodules '**/.env*' .devcontainer .claude docs; do
    if grep -qxF "$pat" "$SEEN_IGNORE"; then ok "default excludes $pat"; else fail "default lacks $pat"; fi
  done
  if grep -Eq '^vendor/bundle|^vendor/custombuilds|^vendor/?\*?$|^vendor$' "$SEEN_IGNORE"; then
    fail "default must not exclude vendor/bundle or vendor/custombuilds"
  else ok "default keeps vendor/bundle and vendor/custombuilds"; fi
else
  fail "no .dockerignore during the build"
fi
if [ -e "$P1/.dockerignore" ]; then fail "default .dockerignore left in the checkout"; else ok "default .dockerignore removed after the build"; fi

echo ""; echo "=== scripts/docker-build.sh: project's own .dockerignore ==="
P2=$WORK/p2; make_project "$P2"; printf 'custom-only\n' > "$P2/.dockerignore"
rm -f "$DOCKER_LOG"; run_build "$P2" || true
if [ "$(cat "$SEEN_IGNORE" 2>/dev/null)" = "custom-only" ]; then ok "build uses the project's .dockerignore unchanged"; else fail "project's .dockerignore was replaced"; fi
if [ "$(cat "$P2/.dockerignore")" = "custom-only" ]; then ok "project's .dockerignore kept after the build"; else fail "project's .dockerignore changed"; fi

echo ""; echo "=== scripts/docker-build.sh: forbidden-path check ==="
for bad in app/vendor/external/spot-x/compose.yml app/vendor/submodules/gem_a/a.gemspec app/.env app/config/.env.production; do
  P3=$WORK/p3-$RANDOM; make_project "$P3"
  rm -f "$DOCKER_LOG"; export MOCK_EXPORT_LISTING="$CLEAN_LISTING $bad"
  rc=0; run_build "$P3" || rc=$?
  if [ "$rc" -ne 0 ]; then ok "build fails when the image contains $bad"; else fail "build passed with $bad in the image"; fi
  if grep -q "^image push\|^push" "$DOCKER_LOG"; then fail "image with $bad was pushed"; else ok "image with $bad is not pushed"; fi
  named=$(sed -E 's#^(.*vendor/(external|submodules))/.*#\1#' <<< "$bad")  # a vendor dir is named once, not file by file
  if grep -qxF "  $named" "$WORK/out.log"; then ok "failure names $named"; else fail "failure does not name $named"; fi
done
export MOCK_EXPORT_LISTING=$CLEAN_LISTING
rm -f "$DOCKER_LOG"; run_build "$P1" || true
if grep -q "^image push reg/app/backend:1.0.0" "$DOCKER_LOG"; then ok "clean image is pushed"; else fail "clean image not pushed"; fi
if grep -q "^rm " "$DOCKER_LOG"; then ok "check container removed"; else fail "check container left behind"; fi

echo ""; echo "=== scripts/image-forbidden-paths.sh ==="
rc=0; bash scripts/image-forbidden-paths.sh > /dev/null 2>&1 || rc=$?
if [ "$rc" -ne 0 ]; then ok "exits non-zero with no image"; else fail "no-arg call succeeded"; fi

# ── real docker (optional) ────────────────────────────────────────────────────
echo ""; echo "=== real build of a fixture image ==="
REAL=$WORK/real; mkdir -p "$REAL"
if docker info > /dev/null 2>&1; then
  ln -s "$(command -v docker)" "$REAL/docker-real"
elif sudo -n docker info > /dev/null 2>&1; then
  printf '#!/bin/bash\nexec sudo -n docker "$@"\n' > "$REAL/docker-real"; chmod +x "$REAL/docker-real"
else
  echo "  skip: no docker daemon"; REAL=""
fi
if [ -n "$REAL" ]; then
  # build/create/export/rm/run go to the daemon, login and push are only logged
  cat > "$REAL/docker" << EOF
#!/bin/bash
echo "\$*" >> "\$DOCKER_LOG"
case "\$1" in login|push) cat > /dev/null; exit 0 ;; image) [ "\$2" = push ] && exit 0 ;; run) [[ "\$*" == *aquasec/trivy* ]] && exec "\$FAKE_TRIVY" "\$@" ;; esac
exec "$REAL/docker-real" "\$@"
EOF
  chmod +x "$REAL/docker"
  P4=$WORK/p4; make_project "$P4"
  printf 'FROM nginx:1.30.6-alpine\nADD . /app\n' > "$P4/Dockerfile"
  TAG=thecore-test/dockerignore:$$
  rc=0
  ( cd "$P4" && PATH="$REAL:$PATH" CI_PROJECT_DIR="$P4" IMAGE_TAG_BACKEND=$TAG \
      CI_REGISTRY=reg CI_REGISTRY_USER=u CI_REGISTRY_PASSWORD=p CI_REGISTRY_IMAGE=reg/app \
      bash "$REPO/scripts/docker-build.sh" "$P4/Dockerfile" 1.0.0 ) > "$WORK/real.log" 2>&1 || rc=$?
  if [ "$rc" -eq 0 ]; then ok "real build from a checkout with vendor/external and .env succeeds"; else fail "real build failed ($rc): $(tail -20 "$WORK/real.log")"; fi
  listing=$("$REAL/docker-real" run --rm --entrypoint find "$TAG" /app 2>/dev/null || true)
  for gone in /app/vendor/external /app/vendor/submodules /app/.env /app/.env.labs /app/config/.env.local /app/log/development.log; do
    if grep -qx "$gone" <<< "$listing"; then fail "image contains $gone"; else ok "image lacks $gone"; fi
  done
  for kept in /app/app/models/a.rb /app/vendor/custombuilds/x/patch.rb /app/log/.keep /app/tmp/.keep; do
    if grep -qx "$kept" <<< "$listing"; then ok "image keeps $kept"; else fail "image lacks $kept"; fi
  done
  # the checker itself flags a real image that carries the forbidden paths
  BAD=$WORK/bad; make_project "$BAD"; printf '\n' > "$BAD/.dockerignore"
  printf 'FROM nginx:1.30.6-alpine\nADD . /app\n' > "$BAD/Dockerfile"
  "$REAL/docker-real" build -q -t "$TAG-bad" "$BAD" > /dev/null
  rc=0; out=$(PATH="$REAL:$PATH" bash scripts/image-forbidden-paths.sh "$TAG-bad" 2>&1) || rc=$?
  if [ "$rc" -ne 0 ] && grep -q "app/vendor/external" <<< "$out" && grep -q "app/.env" <<< "$out"; then
    ok "checker flags a real image with vendor/external and .env"
  else fail "checker missed forbidden paths (rc=$rc): $out"; fi
  "$REAL/docker-real" rmi -f "$TAG" "$TAG-bad" > /dev/null 2>&1 || true
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
