#!/bin/bash -e
# Image SBOM and Trivy scan of a pushed image (#26, thecore ADR 0016 and 0015). Run by
# docker-build.sh right after the push, in the project directory:
#
#   sbom/image-<repo>-<tag>.cdx.json (+ .sha256)  CycloneDX 1.7 by Trivy, of the image as the
#                                                 registry serves it. Missing = exit 1: no image
#                                                 release without its SBOM (ADR 0016).
#   security-reports/trivy-image-<repo>.json      Trivy's vulnerability scan (its own JSON) of the
#                                                 digest the SBOM records. Never fails the build:
#                                                 OS packages are never gated (ADR 0015).
#
# <repo> is the last path segment of the image (backend). The ATOM CI line's release step
# (ci/bin/gitlab-release store) keeps them forever: the SBOM in package `sbom`, the scan in
# `security-reports`.
#
# Trivy is the line's pin, never a second one: ATOM_CI_TRIVY_IMAGE (set by the ci/versions.yml
# include), else read from ATOM_CI_VERSIONS_FILE, else from ATOM_CI_VERSIONS_URL (default: atom-ci/v3's
# ci/versions.yml on raw.githubusercontent.com), the same two variables as bin/check-ci-versions.
# It must be pinned by digest. Registry credentials reach
# Trivy as TRIVY_USERNAME / TRIVY_PASSWORD in the environment (CI_REGISTRY_USER /
# CI_REGISTRY_PASSWORD), never on a command line. The vulnerability DB is cached in the docker
# volume thecore-trivy-cache.
# Usage: image-sbom.sh IMAGE:TAG
set -eo pipefail

IMAGE="$1"
if [ -z "$IMAGE" ] || [[ "$IMAGE" != *:* ]] || [[ "${IMAGE##*/}" != *:* ]]; then
  echo "Usage: $0 IMAGE:TAG" >&2
  exit 2
fi
name="${IMAGE##*/}"; repo="${name%%:*}"; tag="${name#*:}"
OUT_DIR="${CI_PROJECT_DIR:-.}"

trivy_image() {
  local image="${ATOM_CI_TRIVY_IMAGE:-}" versions
  if [ -z "$image" ]; then
    if [ -n "${ATOM_CI_VERSIONS_FILE:-}" ]; then
      versions=$(cat "$ATOM_CI_VERSIONS_FILE")
    else
      versions=$(curl -fsSL "${ATOM_CI_VERSIONS_URL:-https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml}")
    fi
    image=$(sed -nE 's/^[[:space:]]*ATOM_CI_TRIVY_IMAGE:[[:space:]]*"?([^"[:space:]]+)"?.*/\1/p' <<< "$versions" | head -n 1)
  fi
  if [[ "$image" != *@sha256:* ]]; then
    echo "No Trivy pinned by digest from the ATOM CI line's ci/versions.yml (ATOM_CI_TRIVY_IMAGE='$image')." >&2
    return 1
  fi
  echo "$image"
}

if ! TRIVY=$(trivy_image); then
  echo "ERROR: no image SBOM for $IMAGE: the image release is blocked (ADR 0016)." >&2
  exit 1
fi

export TRIVY_USERNAME="${CI_REGISTRY_USER:-}" TRIVY_PASSWORD="${CI_REGISTRY_PASSWORD:-}"
run_pinned_trivy() {
  docker run --rm --network host -e TRIVY_USERNAME -e TRIVY_PASSWORD -e TRIVY_INSECURE \
    -v thecore-trivy-cache:/root/.cache/trivy "$TRIVY" image --quiet --image-src remote "$@"
}

mkdir -p "$OUT_DIR/sbom" "$OUT_DIR/security-reports"
sbom="image-$repo-$tag.cdx.json"
tmp="$OUT_DIR/sbom/.$sbom.tmp"
echo "Image SBOM of $IMAGE with $TRIVY"
if ! run_pinned_trivy --format cyclonedx "$IMAGE" > "$tmp" \
  || ! digest_ref=$(ruby -rjson -e '
      bom = JSON.parse(File.read(ARGV[0]))
      exit 1 unless bom["bomFormat"] == "CycloneDX"
      ref = bom.dig("metadata", "component", "properties").to_a.find { |p| p["name"] == "aquasecurity:trivy:RepoDigest" }
      exit 1 unless ref && ref["value"].include?("@sha256:")
      puts ref["value"]' "$tmp"); then
  rm -f "$tmp"
  echo "ERROR: Trivy wrote no CycloneDX SBOM of $IMAGE: the image release is blocked (ADR 0016)." >&2
  exit 1
fi
mv "$tmp" "$OUT_DIR/sbom/$sbom"
(cd "$OUT_DIR/sbom" && sha256sum "$sbom" > "$sbom.sha256")
echo "Image SBOM: sbom/$sbom ($digest_ref)"

scan="trivy-image-$repo.json"
echo "Vulnerability scan of $digest_ref (a Security report, never blocking)"
if run_pinned_trivy --format json --scanners vuln "$digest_ref" > "$OUT_DIR/security-reports/.$scan.tmp" \
  && [ -s "$OUT_DIR/security-reports/.$scan.tmp" ]; then
  mv "$OUT_DIR/security-reports/.$scan.tmp" "$OUT_DIR/security-reports/$scan"
  echo "Security report: security-reports/$scan"
else
  rm -f "$OUT_DIR/security-reports/.$scan.tmp"
  echo "WARNING: the Trivy scan of $digest_ref failed: no security-reports/$scan for this version (the build goes on)." >&2
fi
