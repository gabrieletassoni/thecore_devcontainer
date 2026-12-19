#!/bin/bash -e
# Fails when a Docker image contains vendor/external, vendor/submodules or a
# .env* file (#27). Lists the image filesystem with docker export, so it works
# on any image (no shell or find needed inside it) and never starts it.
# Gem, node and system files (vendor/bundle, node_modules, usr/) are not ours
# and are ignored. Prints the offending paths, never their contents.
# Usage: image-forbidden-paths.sh IMAGE
set -eo pipefail

IMAGE="$1"
if [ -z "$IMAGE" ]; then
  echo "Usage: $0 IMAGE" >&2
  exit 2
fi

cid=$(docker create --entrypoint true "$IMAGE")
trap 'docker rm -f "$cid" > /dev/null 2>&1 || true' EXIT

found=$(docker export "$cid" | tar -tf - \
  | sed -E 's#^\./##; s#/$##' \
  | grep -E '(^|/)vendor/(external|submodules)(/|$)|(^|/)\.env[^/]*$' \
  | grep -Ev '(^|/)vendor/bundle/|(^|/)node_modules/|^usr/|^(proc|sys|dev)/' \
  | sed -E 's#^((.*/)?vendor/(external|submodules))/.*#\1#' \
  | sort -u || true)

if [ -n "$found" ]; then
  echo "ERROR: image $IMAGE contains forbidden paths (vendor/external, vendor/submodules, .env*):" >&2
  sed 's/^/  /' <<< "$found" >&2
  exit 1
fi
echo "Image $IMAGE contains no vendor/external, vendor/submodules or .env* paths."
