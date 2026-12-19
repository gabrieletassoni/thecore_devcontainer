#!/bin/bash
# Test suite for the image SBOM and Trivy scan of scripts/docker-build.sh (scripts/image-sbom.sh, #26)
# Usage: bash test/image-sbom.sh
# The first part mocks docker (its Trivy output is shaped on a real Trivy 0.75.0 run); the last
# part builds, pushes to a throwaway local registry and runs the real pinned Trivy, and is skipped
# when no docker daemon is reachable (plain or via sudo -n; DOCKER="sudo docker" also works).

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

TRIVY="aquasec/trivy:0.75.0@sha256:af6acf9a6b85dfe389a1941505c0ce9efef52a4719635e1a962f022a3d855daa"
DIGEST="sha256:89752e4ca018819124905ecbc6990f385c0e2aab3b7cf7ccb104d7ad3fc5ab5b"

# ── mocked docker ─────────────────────────────────────────────────────────────
# `docker run <trivy> image ... --format cyclonedx REF` prints a CycloneDX 1.7 BOM whose metadata
# carries the RepoDigest Trivy resolved, `--format json` a vulnerability report; logs and errors go
# to stderr, as Trivy does. MOCK_SBOM_FAIL / MOCK_SCAN_FAIL make that run exit 1.
MOCK=$WORK/mock; mkdir -p "$MOCK"
cat > "$MOCK/docker" << 'EOF'
#!/bin/bash
echo "$*" >> "$DOCKER_LOG"
case "$1" in
  login) cat > /dev/null ;;
  create) echo cid123 ;;
  export) root=$(mktemp -d); mkdir -p "$root/app"; touch "$root/app/a.rb"; (cd "$root" && tar -cf - .); rm -rf "$root" ;;
  run)
    printf 'TRIVY_USERNAME=%s TRIVY_PASSWORD=%s\n' "${TRIVY_USERNAME:-}" "${TRIVY_PASSWORD:-}" >> "$DOCKER_ENV_LOG"
    ref="${*: -1}"; repo="${ref%@*}"; repo="${repo%:*}"
    case "$*" in
      *"--format cyclonedx"*)
        [ -n "${MOCK_SBOM_FAIL:-}" ] && { echo "FATAL unable to find the specified image" >&2; exit 1; }
        cat << JSON
{"\$schema":"http://cyclonedx.org/schema/bom-1.7.schema.json","bomFormat":"CycloneDX","specVersion":"1.7","version":1,
 "metadata":{"tools":{"components":[{"group":"aquasecurity","name":"trivy","version":"0.75.0"}]},
  "component":{"type":"container","name":"$ref","properties":[
   {"name":"aquasecurity:trivy:RepoDigest","value":"$repo@$MOCK_DIGEST"},{"name":"aquasecurity:trivy:RepoTag","value":"$ref"}]}},
 "components":[{"type":"library","name":"bash","version":"5.2.15-2+b9","licenses":[{"license":{"id":"GPL-3.0-only"}}]}]}
JSON
        ;;
      *"--format json"*)
        [ -n "${MOCK_SCAN_FAIL:-}" ] && { echo "FATAL failed to download vulnerability DB" >&2; exit 1; }
        printf '{"SchemaVersion":2,"ArtifactName":"%s","ArtifactType":"container_image","Results":[{"Target":"%s (debian 12.15)","Vulnerabilities":[{"VulnerabilityID":"CVE-2011-3374","PkgName":"apt","InstalledVersion":"2.6.1","Severity":"LOW"}]}]}\n' "$ref" "$ref" ;;
    esac ;;
esac
exit 0
EOF
chmod +x "$MOCK/docker"
export DOCKER_LOG=$WORK/docker.log DOCKER_ENV_LOG=$WORK/docker-env.log MOCK_DIGEST=$DIGEST

make_project() { mkdir -p "$1/app"; echo "class A; end" > "$1/app/a.rb"; }

# Runs docker-build.sh on a fresh project with mocked docker; extra VAR=value args go to its env.
# Sets P (the project) and RC; the output is in $WORK/out.log.
run_build() {
  P=$WORK/p$RANDOM; make_project "$P"; rm -f "$DOCKER_LOG" "$DOCKER_ENV_LOG"; RC=0
  ( cd "$P" && env PATH="$MOCK:$PATH" CI_PROJECT_DIR="$P" IMAGE_TAG_BACKEND=reg.example/grp/app/backend:1.0.0 \
      CI_REGISTRY=reg.example CI_REGISTRY_USER=ci-user CI_REGISTRY_PASSWORD=ci-secret CI_REGISTRY_IMAGE=reg.example/grp/app \
      ATOM_CI_TRIVY_IMAGE="$TRIVY" "$@" bash "$REPO/scripts/docker-build.sh" /etc/thecore/docker/Dockerfile 1.0.0 ) \
    > "$WORK/out.log" 2>&1 || RC=$?
}

SBOM=sbom/image-backend-1.0.0.cdx.json
SCAN=security-reports/trivy-image-backend.json

echo "=== image SBOM and scan after the push ==="
run_build
if [ "$RC" -eq 0 ]; then ok "build succeeds"; else fail "build failed ($RC): $(cat "$WORK/out.log")"; fi
if [ -s "$P/$SBOM" ] && [ -s "$P/$SBOM.sha256" ]; then ok "writes $SBOM and its .sha256"; else fail "no $SBOM (+ .sha256): $(ls -R "$P")"; fi
if (cd "$P/sbom" && sha256sum --check --status "$(basename "$SBOM").sha256" 2> /dev/null); then ok ".sha256 checks with sha256sum -c"; else fail ".sha256 does not check"; fi
if ruby -rjson -e 'b = JSON.parse(File.read(ARGV[0])); exit(b["bomFormat"] == "CycloneDX" && b["specVersion"] == "1.7")' "$P/$SBOM" 2> /dev/null; then
  ok "the SBOM is Trivy's CycloneDX 1.7"; else fail "the SBOM is not CycloneDX 1.7"; fi
if [ -s "$P/$SCAN" ]; then ok "writes the scan $SCAN"; else fail "no scan $SCAN"; fi
runs=$(grep '^run ' "$DOCKER_LOG" || true)
if [ "$(grep -c "$TRIVY" <<< "$runs" || true)" -eq 2 ]; then ok "both Trivy runs use the line's pinned image"; else fail "Trivy runs not on $TRIVY: $runs"; fi
push_line=$(grep -n '^image push' "$DOCKER_LOG" | cut -d: -f1 || true); first_run=$(grep -n '^run ' "$DOCKER_LOG" | head -1 | cut -d: -f1 || true)
if [ -n "$push_line" ] && [ -n "$first_run" ] && [ "$first_run" -gt "$push_line" ]; then ok "Trivy runs after the push"; else fail "Trivy does not run after the push"; fi
if grep -q -- '--format cyclonedx.* reg.example/grp/app/backend:1.0.0$' <<< "$runs"; then ok "the SBOM is taken from the pushed tag in the registry"; else fail "SBOM run: $runs"; fi
if grep -q -- '--image-src remote' <<< "$runs" && ! grep -q 'docker.sock' <<< "$runs"; then ok "Trivy reads the registry, not the local daemon"; else fail "Trivy image source: $runs"; fi
if grep -q -- "--format json.* reg.example/grp/app/backend@$DIGEST\$" <<< "$runs"; then ok "the scan is of the digest the SBOM records"; else fail "scan run: $runs"; fi
if grep -q 'ci-secret' "$DOCKER_LOG" "$WORK/out.log"; then fail "registry password on a command line or in the log"; else ok "registry password never on a command line or in the log"; fi
if grep -qx 'TRIVY_USERNAME=ci-user TRIVY_PASSWORD=ci-secret' "$DOCKER_ENV_LOG" && grep -q -- '-e TRIVY_PASSWORD ' <<< "$runs"; then
  ok "registry credentials reach Trivy through the environment"; else fail "Trivy gets no registry credentials"; fi

echo ""; echo "=== a missing image SBOM fails the build ==="
run_build MOCK_SBOM_FAIL=1
if [ "$RC" -ne 0 ]; then ok "build fails when Trivy writes no SBOM"; else fail "build passed without an SBOM"; fi
if [ -n "$(find "$P/sbom" -mindepth 1 2> /dev/null)" ]; then fail "something left in sbom/: $(ls -A "$P/sbom")"; else ok "nothing left in sbom/"; fi
if grep -q "ADR 0016" "$WORK/out.log"; then ok "the failure says the image release is blocked"; else fail "no blocking message: $(cat "$WORK/out.log")"; fi
if grep -q -- '--format json' "$DOCKER_LOG"; then fail "scan ran without an SBOM"; else ok "no scan without an SBOM"; fi

echo ""; echo "=== the scan never fails the build ==="
run_build MOCK_SCAN_FAIL=1
if [ "$RC" -eq 0 ]; then ok "build succeeds when the scan fails"; else fail "a failed scan failed the build ($RC)"; fi
if [ -s "$P/$SBOM" ]; then ok "the SBOM is still written"; else fail "no SBOM after a failed scan"; fi
if [ -n "$(find "$P/security-reports" -mindepth 1 2> /dev/null)" ]; then fail "a partial scan is left: $(ls -A "$P/security-reports")"; else ok "no scan file, no partial file"; fi
if grep -q "WARNING: the Trivy scan" "$WORK/out.log"; then ok "the log says the scan is missing"; else fail "no warning in the log"; fi

echo ""; echo "=== Trivy comes from the line's ci/versions.yml, pinned by digest ==="
printf 'variables:\n  ATOM_CI_TRIVY_VERSION: "0.75.0"\n  ATOM_CI_TRIVY_IMAGE: "%s"\n' "$TRIVY" > "$WORK/versions.yml"
run_build ATOM_CI_TRIVY_IMAGE= ATOM_CI_VERSIONS_FILE="$WORK/versions.yml"
if [ "$RC" -eq 0 ] && [ "$(grep -c "^run .*$TRIVY" "$DOCKER_LOG" || true)" -eq 2 ]; then ok "without ATOM_CI_TRIVY_IMAGE, the pin is read from versions.yml"
else fail "pin not read from versions.yml ($RC): $(cat "$WORK/out.log")"; fi
OTHER="aquasec/trivy:0.75.0@sha256:1111111111111111111111111111111111111111111111111111111111111111"
printf 'variables:\n  ATOM_CI_TRIVY_IMAGE: "%s"\n' "$OTHER" > "$WORK/versions-url.yml"
run_build ATOM_CI_TRIVY_IMAGE= ATOM_CI_VERSIONS_URL="file://$WORK/versions-url.yml"
if [ "$RC" -eq 0 ] && [ "$(grep -c "^run .*$OTHER" "$DOCKER_LOG" || true)" -eq 2 ]; then
  ok "ATOM_CI_VERSIONS_URL, the drift check's variable, names where the line's versions are"
else fail "pin not read from ATOM_CI_VERSIONS_URL ($RC): $(cat "$WORK/out.log")"; fi
printf 'variables:\n  ATOM_CI_RUBY_VERSION: "3.3.14"\n' > "$WORK/versions-no-trivy.yml"
run_build ATOM_CI_TRIVY_IMAGE= ATOM_CI_VERSIONS_FILE="$WORK/versions-no-trivy.yml"
if [ "$RC" -ne 0 ] && ! grep -q '^run ' "$DOCKER_LOG"; then ok "a line without a Trivy pin fails the build"; else fail "build passed without a Trivy pin"; fi
run_build ATOM_CI_TRIVY_IMAGE=aquasec/trivy:0.75.0
if [ "$RC" -ne 0 ] && ! grep -q '^run ' "$DOCKER_LOG"; then ok "a Trivy pinned by tag only fails the build"; else fail "build passed with Trivy by tag"; fi

echo ""; echo "=== scripts/image-sbom.sh usage ==="
rc=0; bash scripts/image-sbom.sh > /dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then ok "exits 2 with no image"; else fail "no-arg call exit $rc"; fi
rc=0; bash scripts/image-sbom.sh reg.example:5000/app/backend > /dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then ok "exits 2 with an image without a tag"; else fail "untagged image exit $rc"; fi

# ── real docker and Trivy (optional) ──────────────────────────────────────────
echo ""; echo "=== real build, push to a local registry, real Trivy ==="
REAL=$WORK/real; mkdir -p "$REAL"
if [ -n "${DOCKER:-}" ] && $DOCKER info > /dev/null 2>&1; then
  printf '#!/bin/bash\nexec %s "$@"\n' "$DOCKER" > "$REAL/docker-real"; chmod +x "$REAL/docker-real"
elif docker info > /dev/null 2>&1; then
  ln -s "$(command -v docker)" "$REAL/docker-real"
elif sudo -n docker info > /dev/null 2>&1; then
  printf '#!/bin/bash\nexec sudo -n -E docker "$@"\n' > "$REAL/docker-real"; chmod +x "$REAL/docker-real"
else
  echo "  skip: no docker daemon"; REAL=""
fi
if [ -n "$REAL" ]; then
  # login goes nowhere (the registry has no auth); the rest reaches the daemon.
  cat > "$REAL/docker" << EOF
#!/bin/bash
[ "\$1" = login ] && { cat > /dev/null; exit 0; }
exec "$REAL/docker-real" "\$@"
EOF
  chmod +x "$REAL/docker"
  REG=thecore-test-registry-$$
  "$REAL/docker-real" run -d --rm --name "$REG" -p 127.0.0.1::5000 registry:2 > /dev/null
  port=$("$REAL/docker-real" port "$REG" 5000/tcp | head -1 | sed 's/.*://')
  sleep 2
  P5=$WORK/p5; make_project "$P5"
  printf 'FROM debian:bookworm-slim\nADD app /app\n' > "$P5/Dockerfile"
  printf 'Dockerfile\n' > "$P5/.dockerignore"
  TAG=localhost:$port/thecore-test/backend:1.0.0
  rc=0
  ( cd "$P5" && PATH="$REAL:$PATH" CI_PROJECT_DIR="$P5" IMAGE_TAG_BACKEND=$TAG TRIVY_INSECURE=true \
      CI_REGISTRY=localhost:$port CI_REGISTRY_USER=u CI_REGISTRY_PASSWORD=p CI_REGISTRY_IMAGE=localhost:$port/thecore-test \
      ATOM_CI_TRIVY_IMAGE="$TRIVY" bash "$REPO/scripts/docker-build.sh" "$P5/Dockerfile" 1.0.0 ) > "$WORK/real.log" 2>&1 || rc=$?
  if [ "$rc" -eq 0 ]; then ok "real build, push, SBOM and scan succeed"; else fail "real build failed ($rc): $(tail -20 "$WORK/real.log")"; fi
  if (cd "$P5/sbom" && sha256sum --check --status image-backend-1.0.0.cdx.json.sha256 2> /dev/null) \
    && ruby -rjson -e '
      b = JSON.parse(File.read(ARGV[0]))
      digest = b.dig("metadata", "component", "properties").find { |p| p["name"] == "aquasecurity:trivy:RepoDigest" }["value"]
      exit(b["specVersion"] == "1.7" && digest.include?("thecore-test/backend@sha256:") && b["components"].count { |c| c["licenses"] } > 50)' \
      "$P5/sbom/image-backend-1.0.0.cdx.json" 2> /dev/null; then
    ok "real SBOM: CycloneDX 1.7, the pushed digest, OS package licences"
  else fail "real SBOM wrong: $(head -c 300 "$P5/sbom/image-backend-1.0.0.cdx.json" 2> /dev/null)"; fi
  if ruby -rjson -e 'b = JSON.parse(File.read(ARGV[0])); exit(b["ArtifactName"].include?("@sha256:") && b["Results"].is_a?(Array))' \
    "$P5/security-reports/trivy-image-backend.json" 2> /dev/null; then ok "real scan: Trivy JSON of the digest"
  else fail "real scan missing or wrong"; fi
  "$REAL/docker-real" rm -f "$REG" > /dev/null 2>&1 || true
  "$REAL/docker-real" rmi -f "$TAG" > /dev/null 2>&1 || true
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
