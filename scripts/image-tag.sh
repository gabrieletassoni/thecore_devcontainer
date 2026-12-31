#!/bin/bash
# The app image's tag (#142), only sourced (hence no -e of its own), by app-compile.sh and docker-deploy.sh, so that build and
# deploy always agree.
#
#   . image-tag.sh VERSION    VERSION is the version file's content
#
# Reads THECORE_IMAGE_TAG, which the pipeline sets: X.Y.Z-rc.N for a release candidate, or X.Y.Z.
# Its X.Y.Z must be the version file's, which is what the app inside the image reports. Unset or
# empty, the tag is VERSION as it is. Exports:
#
#   IMAGE_TAG                  the tag to build or deploy
#   THECORE_RELEASE_CANDIDATE  N of a given X.Y.Z-rc.N, else empty
#
# Anything else is refused (exit 5): the tag also ends up in the commands docker-deploy.sh runs on the hosts.

IMAGE_TAG="${THECORE_IMAGE_TAG:-$1}"
THECORE_RELEASE_CANDIDATE=""
if [[ -n "${THECORE_IMAGE_TAG:-}" && "$THECORE_IMAGE_TAG" != "$1" ]]; then
    THECORE_RELEASE_CANDIDATE="${THECORE_IMAGE_TAG#"$1-rc."}"
    if ! [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$THECORE_RELEASE_CANDIDATE" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR! THECORE_IMAGE_TAG is '$THECORE_IMAGE_TAG', but the version file says '$1': the tag must be $1 or $1-rc.N, with N from 1 (for example $1-rc.1)" >&2
        exit 5
    fi
fi
export IMAGE_TAG THECORE_RELEASE_CANDIDATE
