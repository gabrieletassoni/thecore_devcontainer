#!/bin/bash -e
set -eo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
echo "Testing docker installation."
docker version

cd "${CI_PROJECT_DIR}"

echo "Building Image $IMAGE_TAG_BACKEND"
DOCKERFILE_LOCATION="$1"

echo "Using $DOCKERFILE_LOCATION for build"
DIRS=$(dirname "$1")
CDELTA=./vendor/custombuilds/$(basename "$DIRS")/

BUNDLE_ENV_FILE=$(mktemp)
chmod 600 "$BUNDLE_ENV_FILE"
DEFAULT_DOCKERIGNORE_CREATED=""
cleanup() {
  rm -f "$BUNDLE_ENV_FILE"
  if [ -n "$DEFAULT_DOCKERIGNORE_CREATED" ]; then rm -f .dockerignore; fi
}
trap cleanup EXIT

# Without a .dockerignore the whole checkout (vendor/external installers with
# their .env, vendor/submodules, local files) would be ADDed to the image (#27).
# A project's own .dockerignore is always kept as it is.
if [ ! -f .dockerignore ]; then
  DEFAULT_DOCKERIGNORE=/etc/thecore/docker/dockerignore.default
  [ -f "$DEFAULT_DOCKERIGNORE" ] || DEFAULT_DOCKERIGNORE="$SCRIPT_DIR/../docker/dockerignore.default"
  echo "No .dockerignore in the project: using $DEFAULT_DOCKERIGNORE"
  cp "$DEFAULT_DOCKERIGNORE" .dockerignore
  DEFAULT_DOCKERIGNORE_CREATED=1
fi

for var in $(compgen -v | grep '^BUNDLE_'); do
  printf 'export %s=%q\n' "$var" "${!var}" >> "$BUNDLE_ENV_FILE"
done

# A release candidate's number, from app-compile.sh: a label of its own, next to the version (#142).
LABELS=()
if [ -n "${THECORE_RELEASE_CANDIDATE:-}" ]; then
  LABELS=(--label "io.github.gabrieletassoni.thecore.release-candidate=$THECORE_RELEASE_CANDIDATE")
fi

DOCKER_BUILDKIT=1 docker build -f "$DOCKERFILE_LOCATION" --no-cache --pull --network=host -t "${IMAGE_TAG_BACKEND}" \
    --build-arg "CUSTOMBUILDDIR=$CDELTA" \
    --build-arg "CI_REGISTRY_IMAGE=${CI_REGISTRY_IMAGE}" \
    --build-arg "CI_COMMIT_TAG=$2" \
    "${LABELS[@]}" \
    --secret id=bundle_env,src="$BUNDLE_ENV_FILE" .

echo "Checking $IMAGE_TAG_BACKEND for forbidden paths"
"$SCRIPT_DIR/image-forbidden-paths.sh" "${IMAGE_TAG_BACKEND}"

echo "Login at $CI_REGISTRY"
echo "$CI_REGISTRY_PASSWORD" | docker login "$CI_REGISTRY" -u "$CI_REGISTRY_USER" --password-stdin

echo "Pushing Image $IMAGE_TAG_BACKEND"
docker image push "${IMAGE_TAG_BACKEND}"

# Image SBOM (blocking: no SBOM fails the job, so no release and no deploy follow) and Trivy scan
# (never blocking) of the pushed image, for the release step to keep forever (#26, ADR 0016).
"$SCRIPT_DIR/image-sbom.sh" "${IMAGE_TAG_BACKEND}"
