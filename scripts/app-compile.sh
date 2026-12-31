#!/bin/bash -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo Getting the version from version file
version=$(tr -d '\n' < version)

# A new tag has been added to the repository, so we need to compile the images
CURDIR=$(pwd)

# The pipeline's THECORE_IMAGE_TAG (X.Y.Z-rc.N), else the version: only the tag changes, the app
# inside always carries the version file's X.Y.Z (#142).
# shellcheck source=scripts/image-tag.sh
. "$SCRIPT_DIR/image-tag.sh" "$version"
export IMAGE_TAG_BACKEND=${CI_REGISTRY_IMAGE}/backend:$IMAGE_TAG
echo "Building $IMAGE_TAG_BACKEND"

# If $CURDIR/Dockerfile exists, use it
if [ -f "$CURDIR/Dockerfile" ]; then
    echo "Using Dockerfile in $CURDIR"

    "$SCRIPT_DIR/docker-build.sh" "$CURDIR/Dockerfile" "$version"
else
    echo "Using Dockerfile in /etc/thecore/docker"
    # If $CURDIR/Dockerfile does not exist, use the one in /etc/thecore/docker
    # This is the default location for the Dockerfile
    "$SCRIPT_DIR/docker-build.sh" "/etc/thecore/docker/Dockerfile" "$version"
fi

echo "Building $IMAGE_TAG_BACKEND done"
