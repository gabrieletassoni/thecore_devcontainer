#!/bin/bash
# Test suite for the documentation cleanup of both bases, Dockerfile.common and Dockerfile.runtime (#28, #78)
# Usage: bash test/debian-copyright-kept.sh
# Needs a real Docker daemon (DOCKER overrides the command, e.g. DOCKER="sudo docker").
#
# The image must keep /usr/share/doc/*/copyright: they are the only licence data of the
# OS packages, and SBOM/licence scanners (Trivy, Syft) read them. Everything else under
# /usr/share/doc and /usr/share/man goes, as os/01_nodoc already does for new packages.
#
# A full base-image build is too heavy for a test, so this builds a minimal Debian layer
# (TEST_IMAGE, default debian:bookworm, the Debian of ruby:*-bookworm) that reproduces
# the base image's history: packages installed before os/01_nodoc (full docs, as in the
# ruby base), then os/01_nodoc, then the cleanup RUN step taken verbatim from each base Dockerfile.

set -euo pipefail
cd "$(dirname "$0")/.."

DOCKER="${DOCKER:-docker}"
IMAGE="${TEST_IMAGE:-debian:bookworm}"
TAG="thecore-test-copyright-kept:$$"
PASS=0; FAIL=0

ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK=$(mktemp -d)
cleanup() { rm -rf "$WORK"; $DOCKER image rm -f "$TAG" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# The RUN instruction of a Dockerfile that cleans /usr/share/doc, with its continuation lines.
cleanup_step_of() {
  awk '
    /^RUN / { buf = ""; inrun = 1 }
    inrun { buf = buf $0 "\n"; if ($0 !~ /\\[[:space:]]*$/) { if (buf ~ /usr\/share\/doc/) { printf "%s", buf; exit } inrun = 0 } }
  ' "$1"
}

in_image() { $DOCKER run --rm "$TAG" sh -c "$1"; }

mkdir -p "$WORK/os"
cp os/01_nodoc "$WORK/os/01_nodoc"

# Both bases clean their docs: the full one (build, CI, dev) and the slim runtime one (deploy).
for dockerfile in Dockerfile.common Dockerfile.runtime; do
  echo "$dockerfile cleanup step"
  cleanup_step=$(cleanup_step_of "$dockerfile")
  if [[ -n "$cleanup_step" ]]; then ok "found the RUN step that cleans /usr/share/doc"
  else fail "no RUN step in $dockerfile cleans /usr/share/doc"; continue; fi

  cat > "$WORK/Dockerfile" <<EOF
FROM $IMAGE
# Installed before 01_nodoc, like the packages of the ruby base image: full docs.
RUN apt-get update && apt-get install -y --no-install-recommends less
COPY os/01_nodoc /etc/dpkg/dpkg.cfg.d/01_nodoc
# Installed after 01_nodoc, like the packages of the base Dockerfiles: copyright only.
RUN apt-get install -y --no-install-recommends file
$cleanup_step
EOF

  echo "Built image ($dockerfile)"
  if ! $DOCKER build -q -t "$TAG" "$WORK" >"$WORK/build.log" 2>&1; then
    cat "$WORK/build.log"
    fail "test image builds"
    continue
  fi

  # Every installed package that shipped a copyright file still has it.
  # shellcheck disable=SC2016 # expands inside the container
  missing=$(in_image 'for p in $(dpkg-query -W -f="\${Package}\n"); do
    c=$(dpkg -L "$p" 2>/dev/null | grep -m1 "^/usr/share/doc/[^/]*/copyright$") || continue
    [ -f "$c" ] || echo "$c"; done')
  if [[ -z "$missing" ]]; then ok "every package keeps its /usr/share/doc/*/copyright"
  else fail "copyright files deleted: $(echo "$missing" | head -5 | tr '\n' ' ')"; fi

  for pkg in less file libc6; do
    if in_image "test -s /usr/share/doc/$pkg/copyright"; then ok "$pkg copyright present"
    else fail "$pkg copyright missing"; fi
  done

  others=$(in_image 'find /usr/share/doc -mindepth 1 ! -type d ! -xtype d ! -name copyright | head -5')
  if [[ -z "$others" ]]; then ok "nothing but copyright files left under /usr/share/doc"
  else fail "other docs left: $(echo "$others" | tr '\n' ' ')"; fi

  if in_image 'test ! -e /usr/share/man'; then ok "/usr/share/man removed"
  else fail "/usr/share/man still present"; fi

  $DOCKER image rm -f "$TAG" >/dev/null 2>&1 || true
done

echo; echo "$PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
