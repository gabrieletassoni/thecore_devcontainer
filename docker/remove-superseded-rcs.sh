#!/bin/bash
# Removes from the Docker host the release candidates of an app image that the installed tag
# supersedes (#142): tagged, `docker image prune -f` would keep them for ever.
#
# Usage: remove-superseded-rcs.sh IMAGE:TAG, run by docker-deploy.sh after `docker compose up`, only
# when the pipeline gave the tag. Never fails the deploy.
#
# Only the same image's X.Y.Z-rc.N older than TAG (X.Y.Z comes after all its rcs) and named by no
# container, in any state: the host is shared, and an overlapping deploy may have pulled a newer rc
# or have Created containers (#34). Never with -f, never a stable tag, never a container.

IMAGE="$1"
REPO="${IMAGE%:*}"; TAG="${IMAGE##*:}"
USED=$(docker ps -a --format '{{.Image}}') || exit 0

# sort -V puts `~` before the end of the line: 1.2.3~rc.2, 1.2.3~rc.10, 1.2.3
{ docker image ls --format '{{.Tag}}' "$REPO" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$'; echo "$TAG"; } |
    sed 's/-rc\./~rc./' | sort -Vu | sed 's/~rc\./-rc./' |
    while read -r tag; do
        [[ "$tag" != "$TAG" ]] || break
        grep -qxF "$REPO:$tag" <<< "$USED" || docker image rm "$REPO:$tag"
    done
exit 0
