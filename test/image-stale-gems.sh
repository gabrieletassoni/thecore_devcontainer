#!/bin/bash
# Test suite for docker/Dockerfile: gem versions the Gemfile.lock doesn't select never stay in the image (#65)
# Usage: bash test/image-stale-gems.sh
# Needs a docker daemon (plain or via sudo -n) and rubygems.org. docker/Dockerfile builds in two
# stages: gems on THECORE_BUILDER_IMAGE (default gabrieletassoni/thecore-common:3), the app on
# THECORE_RUNTIME_IMAGE (default gabrieletassoni/thecore:3); set both to test locally built images.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

if docker info > /dev/null 2>&1; then DOCKER=(docker)
elif sudo -n docker info > /dev/null 2>&1; then DOCKER=(sudo -n docker)
else echo "ERROR: no docker daemon" >&2; exit 1; fi

WORK=$(mktemp -d)
TAG=thecore-test/stale-gems:$$
trap 'rm -rf "$WORK"; "${DOCKER[@]}" rmi -f "$TAG" > /dev/null 2>&1 || true' EXIT

# A checkout after the CI job extracted its vendor/bundle cache: an earlier build left rubyzip 3.7.1,
# the lock now selects 3.9.0.
APP=$WORK/app; GEMS=$APP/vendor/bundle/ruby/3.3.0
mkdir -p "$GEMS/gems/rubyzip-3.7.1/lib" "$GEMS/specifications"
printf 'source "https://rubygems.org"\ngem "rubyzip", "3.9.0"\n' > "$APP/Gemfile"
cat > "$APP/Gemfile.lock" << 'EOF'
GEM
  remote: https://rubygems.org/
  specs:
    rubyzip (3.9.0)

PLATFORMS
  ruby

DEPENDENCIES
  rubyzip (= 3.9.0)
EOF
echo 'module Zip; end' > "$GEMS/gems/rubyzip-3.7.1/lib/zip.rb"
cat > "$GEMS/specifications/rubyzip-3.7.1.gemspec" << 'EOF'
Gem::Specification.new do |s|
  s.name = "rubyzip"
  s.version = "3.7.1"
  s.summary = "left by an earlier build"
  s.authors = ["test"]
  s.files = ["lib/zip.rb"]
end
EOF
: > "$WORK/bundle_env"

echo "=== docker/Dockerfile: real build with an old gem in vendor/bundle ==="
rc=0
DOCKER_BUILDKIT=1 "${DOCKER[@]}" build -f "$REPO/docker/Dockerfile" --no-cache --network=host -t "$TAG" \
  --build-arg THECORE_BUILDER_IMAGE="${THECORE_BUILDER_IMAGE:-gabrieletassoni/thecore-common:3}" \
  --build-arg THECORE_RUNTIME_IMAGE="${THECORE_RUNTIME_IMAGE:-gabrieletassoni/thecore:3}" \
  --secret "id=bundle_env,src=$WORK/bundle_env" "$APP" > "$WORK/build.log" 2>&1 || rc=$?
if [ "$rc" -eq 0 ]; then ok "image builds"; else fail "build failed ($rc): $(tail -20 "$WORK/build.log")"; fi

if [ "$rc" -eq 0 ]; then
  listing=$("${DOCKER[@]}" run --rm --entrypoint find "$TAG" /app/vendor/bundle -maxdepth 5 -name 'rubyzip-*' || true)
  if grep -q 'rubyzip-3\.7\.1' <<< "$listing"; then fail "rubyzip 3.7.1 still in the image: $(tr '\n' ' ' <<< "$listing")"; else ok "rubyzip 3.7.1 (not in the lock) is gone"; fi
  if grep -q 'specifications/rubyzip-3\.9\.0\.gemspec' <<< "$listing"; then ok "rubyzip 3.9.0 (in the lock) is kept"; else fail "rubyzip 3.9.0 missing"; fi
  version=$("${DOCKER[@]}" run --rm --entrypoint bash -w /app "$TAG" -c 'bundle exec ruby -e "require %q(zip); print Gem.loaded_specs[%q(rubyzip)].version"' 2>&1 || true)
  if [ "$version" = "3.9.0" ]; then ok "the app loads rubyzip 3.9.0"; else fail "the app loads: $version"; fi
  own=$("${DOCKER[@]}" run --rm --entrypoint gem "$TAG" list -e bundler 2>&1 || true)
  if grep -q '4\.0\.20' <<< "$own"; then ok "the image's own Bundler is kept"; else fail "the image's own Bundler is gone: $own"; fi
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
