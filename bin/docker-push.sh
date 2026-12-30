#!/bin/bash -e
# Sourced by bin/build-image: pushes the candidate tag, when there is one. Never a release tag: only
# promote.yml moves those, to a candidate that passed GitLab's acceptance (#119).

[[ -z "$DOCKERTAG" ]] && exit 1

if [[ -n "$CANDIDATE_TAG" ]]; then
    docker push "$DOCKERTAG:$CANDIDATE_TAG"
else
    echo "$DOCKERTAG: built, not pushed (only main.yml pushes, as a candidate)"
fi
