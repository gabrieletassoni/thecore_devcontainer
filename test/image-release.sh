#!/bin/bash
# Test suite for bin/image-release (#119): the record and the tags of a candidate build, its promotion
# to the release tags, the clean-up of old candidates, the GitLab side's search for one to test.
# Usage: bash test/image-release.sh
# Runs the real command against stand-ins for Docker Hub, gh and glab (test/fixtures): needs Ruby,
# jq, unzip and python3, no docker, no network.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else fail "$desc"; fi; }
has() { grep -qF -- "$1" <<< "$2"; }
lacks() { ! has "$@"; }

WORK=$(mktemp -d)
SERVER= N=0
trap '[ -z "$SERVER" ] || kill "$SERVER" 2> /dev/null; rm -rf "$WORK"' EXIT
export PATH="$REPO/test/fixtures/image-release:$PATH"
export DOCKERUSER=ci DOCKERHUB_USERNAME=ci DOCKERHUB_TOKEN=hub-token GITHUB_REPOSITORY=o/images
export FAKE_GITHUB=$WORK/github.json

IMAGES="thecore-runtime thecore-common vscode-devcontainers-thecore thecore"
DEV=vscode-devcontainers-thecore

# hub: a fresh, empty registry.
hub() {
  [ -z "$SERVER" ] || { kill "$SERVER"; wait "$SERVER" 2> /dev/null || true; }
  HUB=$WORK/hub-$((++N)); mkdir -p "$HUB/tags"; : > "$HUB/writes"
  registry "$HUB" & SERVER=$!
  for _ in $(seq 100); do [ -e "$HUB/port" ] && break; sleep 0.05; done
  export IMAGE_RELEASE_HOST=http://127.0.0.1:$(cat "$HUB/port")
}
tag() { mkdir -p "$HUB/tags/$1"; echo "$3" > "$HUB/tags/$1/$2"; }   # tag IMAGE TAG DIGEST
at() { cat "$HUB/tags/$1/$2" 2> /dev/null || echo none; }            # at IMAGE TAG
# build ID CREATED TAG...: the four images built at CREATED, tagged.
build() {
  local id=$1 created=$2 image; shift 2
  for image in $IMAGES; do
    local digest; digest=$(registry image "$HUB" "$image" "$created" "$id")
    for t in "$@"; do tag "$image" "$t" "$digest"; done
  done
}
# tags TAG: what the four images' TAG name, one line.
tags() { local i; for i in $IMAGES; do at "$i" "$1"; done | xargs; }

# github RUN_JSON_PATCH: the forge holds the record of build $1 (its four digests), with run 7 patched by $2
# and the artifact by $3.
github() {
  local hex; hex=$(at $DEV "3-candidate-$1"); hex=${hex#sha256:}
  jq -n --arg hex "$hex" --argjson record "$(record_of "$1")" --argjson run "${2:-{\}}" --argjson artifact "${3:-{\}}" '
    {artifacts: [{id: 5, name: "candidate-\($hex)", expired: false, workflow_run: {id: 7}} + $artifact],
     runs: {"7": ({id: 7, path: ".github/workflows/main.yml", head_branch: "release/3", event: "push", head_sha: "abc1",
                   repository: {full_name: "o/images"}, head_repository: {full_name: "o/images"}} + $run)},
     files: {"5": $record}}' > "$FAKE_GITHUB"
}
record_of() {
  local i; for i in $IMAGES; do jq -n --arg i "$i" --arg d "$(at "$i" "3-candidate-$1")" '{($i): $d}'; done \
    | jq -s --arg v "${VERSION:-3.2026.12.30}" '{version: $v, sha: "abc1", images: add}'
}
promote() { bin/image-release promote --digest "$1" --starter "${STARTER-Bot}" --without-gitlab "${WITHOUT_GITLAB:-false}" --output "$WORK/output" 2>&1; }

echo "=== promote ==="
hub
build old 2026-12-29T02:00:00Z 3 latest 3.2026.12.29
build 100-1 2026-12-30T02:00:00Z 3-candidate-100-1 3-candidate
github 100-1
candidate=$(tags 3-candidate-100-1); old=$(tags 3.2026.12.29)
rc=0; out=$(promote "$(at $DEV 3-candidate)") || rc=$?
check "a green candidate is promoted (rc $rc: $(tail -1 <<< "$out"))" [ "$rc" = 0 ]
for t in 3 latest 3.2026.12.30; do
  check ":$t of the four images names exactly that build's digests" [ "$(tags $t)" = "$candidate" ]
done
check "the previous version keeps its own tag" [ "$(tags 3.2026.12.29)" = "$old" ]
check "the version and the commit go to the workflow, for the GitHub Release" [ "$(sort "$WORK/output" | xargs)" = "sha=abc1 version=3.2026.12.30" ]
check "every version tag moves before the first floating one, :3 last" \
  [ "$(cut -d: -f2 "$HUB/writes" | cut -d' ' -f1 | uniq | xargs)" = "3.2026.12.30 latest 3" ]

rc=0; out=$(STARTER=User WITHOUT_GITLAB=true promote "$(at $DEV 3-candidate)") || rc=$?
check "a person may promote without GitLab's result by saying so, and the log says it (rc $rc: $out)" \
  bash -c '[ "$0" = 0 ] && [[ "$1" == *"without GitLab"* ]]' "$rc" "$out"

writes() { wc -l < "$HUB/writes"; }
before=$(writes); rc=0; out=$(promote "$(at $DEV 3-candidate)") || rc=$?
check "promoting it again changes nothing and is green (rc $rc)" [ "$rc $(writes)" = "0 $before" ]

echo "=== promote refuses, before any tag moves ==="
# refused DESC DIGEST TEXT
refused() {
  local rc=0 out before; before=$(cat "$HUB/writes")
  out=$(promote "$2") || rc=$?
  check "$1 (rc $rc: $out)" bash -c '[ "$0" = 1 ] && [ "$1" = "$2" ] && [[ "$3" == *"$4"* ]]' "$rc" "$before" "$(cat "$HUB/writes")" "$out" "$3"
}
hub
build old 2026-12-29T02:00:00Z 3 latest 3.2026.12.29
build 100-1 2026-12-30T02:00:00Z 3-candidate-100-1 3-candidate
candidate=$(at $DEV 3-candidate)
github 100-1
STARTER=User refused "a good candidate, when a person starts it without saying that GitLab's result is skipped" "$candidate" "GitLab"
STARTER='' refused "the same when nobody knows who starts it" "$candidate" "GitLab"
refused "a digest that is no candidate's: the released :3 itself" "$(at $DEV 3)" "is not a current candidate"
refused "another image's digest of the same build" "$(at thecore 3-candidate)" "is not a current candidate"
github 100-1 '{}' '{"expired": true}'
refused "a candidate whose record expired" "$candidate" "is not a current candidate"
github 100-1 '{"head_branch": "feature/x"}'
refused "a build of another branch" "$candidate" "is not a current candidate"
github 100-1 '{"path": ".github/workflows/other.yml"}'
refused "a record another workflow left" "$candidate" "is not a current candidate"
github 100-1 '{"event": "pull_request"}'
refused "a pull request's run" "$candidate" "is not a current candidate"
github 100-1 '{"head_repository": {"full_name": "x/images"}}'
refused "a fork's branch named release/3" "$candidate" "is not a current candidate"
github 100-1 '{"head_sha": "other"}'
refused "a record of another commit than its run's" "$candidate" "is not the one of that build"
VERSION='3.2026.12.30; x' github 100-1
refused "a record with a version that is not one" "$candidate" "is not the one of that build"
github 100-1; jq '.files["5"].images |= del(.thecore)' "$FAKE_GITHUB" > "$WORK/x" && mv "$WORK/x" "$FAKE_GITHUB"
refused "a record without one of the four images" "$candidate" "is not the one of that build"
github 100-1; hex=$(at thecore 3-candidate); mv "$HUB/blobs/${hex#sha256:}" "$WORK/kept"
refused "a build with an image no longer in the registry" "$candidate" "no longer in the registry"
mv "$WORK/kept" "$HUB/blobs/${hex#sha256:}"

build 200-1 2026-12-30T09:00:00Z newer
tag thecore 3 "$(at thecore newer)"
refused "an older build than the one any release tag names" "$candidate" "thecore:3 already names a newer build"

for args in "promote" "promote --digest latest" "promote --digest sha256:12" "cleanup --days x" "announce" "nope" ""; do
  rc=0; bin/image-release $args > /dev/null 2>&1 || rc=$?
  check "'$args' is a usage error (rc $rc)" [ "$rc" = 2 ]
done

echo "=== the commit of the released build ==="
# released SHA COMPARE [ARTIFACT_PATCH]: the forge also holds the record of the released build, of commit SHA (run 8),
# and says COMPARE of the candidate's commit (abc1) against it; none: it does not know one of the two commits.
released() {
  local hex; hex=$(at $DEV 3); hex=${hex#sha256:}
  github 100-1
  jq --arg hex "$hex" --arg sha "$1" --arg compare "$2" --argjson artifact "${3:-{\}}" '
    .artifacts += [{id: 6, name: "candidate-\($hex)", expired: false, workflow_run: {id: 8}} + $artifact]
    | .runs["8"] = (.runs["7"] + {id: 8, head_sha: $sha})
    | .files["6"] = (.files["5"] | .sha = $sha | .images["vscode-devcontainers-thecore"] = "sha256:\($hex)")
    | .compare = (if $compare == "none" then {} else {"\($sha)...abc1": $compare} end)' "$FAKE_GITHUB" > "$WORK/x"
  mv "$WORK/x" "$FAKE_GITHUB"
}
# allowed DESC: the candidate gets the release tags, whatever was there.
allowed() {
  local rc=0 out; out=$(promote "$candidate") || rc=$?
  check "$1 (rc $rc: $(tail -1 <<< "$out"))" [ "$rc $(tags 3)" = "0 $(tags 3-candidate)" ]
}
# newer_build: a candidate built after the released one, as a re-run or a night of any commit is.
newer_build() {
  hub
  build b 2026-12-30T05:00:00Z 3 latest 3.2026.12.30
  build 100-1 2026-12-30T09:00:00Z 3-candidate-100-1 3-candidate
  candidate=$(at $DEV 3-candidate)
}
newer_build
released new1 behind
refused "a newer build of an older commit than the released one (a re-run of its run)" "$candidate" "is older than the released one"
newer_build; released abc1 identical
allowed "the same commit built again, a night's Debian fixes, is promoted"
newer_build; released old1 ahead
allowed "a newer commit is promoted"
newer_build; released new1 diverged
allowed "a commit that is not an ancestor of the released one is promoted"
newer_build; released new1 behind '{"expired": true}'
allowed "a released build whose record expired holds nothing back: its commit is unknown, the dates decide"
newer_build; released gone none
allowed "nor does a released commit the forge no longer has (a rewritten history)"
newer_build; released new1 behind; tag $DEV 3 "$(registry image "$HUB" $DEV 2026-12-29T02:00:00Z old)"
refused "after a promotion cut short, the commit of the build :latest names counts too" "$candidate" "is older than the released one"
newer_build; released new1 error
refused "a forge that cannot compare the commits: nothing is promoted unproved" "$candidate" "HTTP 502"

echo "=== an interrupted promotion ==="
hub
build old 2026-12-29T02:00:00Z 3 latest 3.2026.12.29
build 100-1 2026-12-30T02:00:00Z 3-candidate-100-1 3-candidate
github 100-1
echo latest > "$HUB/fail"
rc=0; out=$(promote "$(at $DEV 3-candidate)") || rc=$?
check "a registry error stops it, red, with :3 still whole (rc $rc: $(tail -1 <<< "$out"))" \
  [ "$rc $(tags 3)" = "1 $(tags 3.2026.12.29)" ]
rm "$HUB/fail"
rc=0; out=$(promote "$(at $DEV 3-candidate)") || rc=$?
check "running it again completes it (rc $rc)" [ "$rc $(tags 3) $(tags latest)" = "0 $(tags 3-candidate) $(tags 3-candidate)" ]

echo "=== a build becomes the candidate ==="
hub
build old 2026-12-29T02:00:00Z 3 latest 3.2026.12.29 3-candidate
build 100-1 2026-12-30T02:00:00Z 3-candidate-100-1
rc=0; out=$(bin/image-release record --build 100-1 --sha abc1 --version 3.2026.12.30 --file "$WORK/candidate.json" --output "$WORK/record-output" 2>&1) || rc=$?
check "the record holds the version, the commit and the four digests (rc $rc: $out)" \
  [ "$(jq -Sc . "$WORK/candidate.json")" = "$(record_of 100-1 | jq -Sc .)" ]
hex=$(at $DEV 3-candidate-100-1)
check "its artifact is named after the dev image's digest" [ "$(cat "$WORK/record-output")" = "artifact=candidate-${hex#sha256:}" ]
check "recording moves no tag" [ "$(writes)" = 0 ]
rc=0; out=$(bin/image-release announce --file "$WORK/candidate.json" 2>&1) || rc=$?
check "announced, :3-candidate names that build (rc $rc: $out)" [ "$rc $(tags 3-candidate)" = "0 $(tags 3-candidate-100-1)" ]
check "the dev image last: GitLab looks at that one" has "$DEV:3-candidate " "$(tail -1 "$HUB/writes")"
check "no release tag moved" [ "$(tags 3) $(tags latest)" = "$(tags 3.2026.12.29) $(tags 3.2026.12.29)" ]
rc=0; out=$(bin/image-release record --build 9-9 --sha abc1 --version 3.2026.12.30 --file "$WORK/none.json" 2>&1) || rc=$?
check "a build that did not push the four images leaves no record (rc $rc: $out)" [ "$rc" = 1 ] && check "  no file" [ ! -e "$WORK/none.json" ]

echo "=== clean-up ==="
touch -d '15 days ago' "$HUB"/tags/*/3 "$HUB"/tags/*/3.2026.12.29 "$HUB"/tags/*/3-candidate
build 50-2 2026-12-14T02:00:00Z 3-candidate-50-2; touch -d '15 days ago' "$HUB"/tags/*/3-candidate-50-2
build 60-1 2026-12-17T02:00:00Z 3-candidate-60-1; touch -d '13 days ago' "$HUB"/tags/*/3-candidate-60-1
: > "$HUB/writes"
rc=0; out=$(bin/image-release cleanup --days 14 2>&1) || rc=$?
check "the four tags of a build older than 14 days are deleted, and nothing else (rc $rc)" \
  [ "$rc $(sort "$HUB/writes" | xargs)" = "0 $(for i in $IMAGES; do echo "delete $i:3-candidate-50-2"; done | sort | xargs)" ]

echo "=== a candidate nobody promotes ==="
hub
build old 2026-12-29T02:00:00Z 3 latest old
check "with no candidate yet nothing is overdue" bin/image-release overdue --hours 12
build new "$(date -u -d '1 hour ago' +%FT%TZ)" 3-candidate
check "a recent candidate still has time" bin/image-release overdue --hours 12
build stuck "$(date -u -d '13 hours ago' +%FT%TZ)" 3-candidate
rc=0; out=$(bin/image-release overdue --hours 12 2>&1) || rc=$?
check "an older one is red (rc $rc: $out)" [ "$rc" = 1 ]
build done "$(date -u -d '13 hours ago' +%FT%TZ)" 3-candidate 3 latest
check "once promoted it is not" bin/image-release overdue --hours 12
tag thecore 3 "$(at thecore old)"
rc=0; out=$(bin/image-release overdue --hours 12 2>&1) || rc=$?
check "a promotion cut short is, naming the tag it did not move (rc $rc: $out)" bash -c '[ "$0" = 1 ] && [[ "$1" == *"thecore:3"* && "$1" != *"$2:3"* ]]' "$rc" "$out" "$DEV"

echo "=== the tag bin/build-image pushes ==="
# Only docker is a stand-in: the tag bin/build-image pushed is the one bin/image-release looks for and cleans up.
mkdir -p "$WORK/bin"; printf '#!/bin/bash\n[ "$1" != push ] || echo "$2" >> "%s"\n' "$WORK/pushed" > "$WORK/bin/docker"; chmod +x "$WORK/bin/docker"
PATH="$WORK/bin:$PATH" CANDIDATE=77-3 bin/build-for-deploy > /dev/null
pushed=$(cut -d: -f2 "$WORK/pushed")
hub; build pushed 2026-12-30T02:00:00Z "$pushed"
rc=0; out=$(bin/image-release record --build 77-3 --sha abc1 --version 3.2026.12.30 --file "$WORK/pushed.json" 2>&1) || rc=$?
check "its record is found under that tag, $pushed (rc $rc)" [ "$rc $(jq -r .images.thecore "$WORK/pushed.json")" = "0 $(at thecore "$pushed")" ]
touch -d '15 days ago' "$HUB"/tags/*/"$pushed"
rc=0; out=$(bin/image-release cleanup --days 14 2>&1) || rc=$?
check "and it is cleaned up when old (rc $rc)" [ "$rc $(at thecore "$pushed")" = "0 none" ]

echo "=== the candidate GitLab has not tested ==="
export FAKE_PIPELINES=$WORK/pipelines; : > "$FAKE_PIPELINES"
# As in GitLab's job: no registry login.
hub; build next "$(date -u +%FT%TZ)" 3-candidate
untested() { env -u DOCKERHUB_USERNAME -u DOCKERHUB_TOKEN bin/image-release untested --project g/acceptance --file "$WORK/dotenv" 2>&1; }
dev=$(at $DEV 3-candidate)
rc=0; out=$(untested) || rc=$?
check "a new candidate is handed over by digest (rc $rc: $out)" [ "$rc $(cat "$WORK/dotenv")" = "0 CANDIDATE_DIGEST=$dev" ]
echo "Candidate $dev" > "$FAKE_PIPELINES"
rc=0; out=$(untested) || rc=$?
check "one with a pipeline of its own, whatever its result, is not (rc $rc: $out)" [ "$rc $(cat "$WORK/dotenv")" = "0 CANDIDATE_DIGEST=" ]
rc=0; out=$(FAKE_GLAB_FAIL=1 untested) || rc=$?
check "when GitLab cannot be asked it is red, not tested again (rc $rc: $out)" [ "$rc" = 1 ]
rm "$HUB/tags/$DEV/3-candidate"
rc=0; out=$(untested) || rc=$?
check "with no candidate at all there is none (rc $rc: $out)" [ "$rc $(cat "$WORK/dotenv")" = "0 CANDIDATE_DIGEST=" ]

echo "=== github-release: the GitHub Release of a promoted version ==="
echo '{}' > "$FAKE_GITHUB"
github_release() { bin/image-release github-release --version "$1" --sha "$2" 2>&1; }
# published VERSION: the commits its git tag and its Release name, and whether it is the latest one.
published() { jq -r --arg v "$1" '[.tags[$v], .releases[$v].target_commitish, .releases[$v].make_latest] | join(" ")' "$FAKE_GITHUB"; }
rc=0; out=$(github_release 3.2026.12.30 abc1) || rc=$?
check "the first promotion of a day creates it on the build's commit (rc $rc: $out)" [ "$rc $(published 3.2026.12.30)" = "0 abc1 abc1 true" ]
check "its notes name the four images at that version" \
  [ "$(jq -r '.releases["3.2026.12.30"].body' "$FAKE_GITHUB" | grep -o 'ci/[^`]*' | xargs)" = "$(for i in $IMAGES; do echo "ci/$i:3.2026.12.30"; done | xargs)" ]
before=$(cat "$FAKE_GITHUB"); rc=0; out=$(github_release 3.2026.12.30 abc1) || rc=$?
check "the same build again changes nothing (rc $rc: $out)" [ "$rc $(cat "$FAKE_GITHUB")" = "0 $before" ]
rc=0; out=$(github_release 3.2026.12.30 def2) || rc=$?
check "a second promotion of the day moves it and its tag to the new commit (rc $rc: $out)" [ "$rc $(published 3.2026.12.30)" = "0 def2 def2 true" ]
jq '.releases["3.2026.12.30"].target_commitish = "abc1"' "$FAKE_GITHUB" > "$WORK/half" && mv "$WORK/half" "$FAKE_GITHUB"
rc=0; out=$(github_release 3.2026.12.30 def2) || rc=$?
check "one cut short after the tag is completed (rc $rc: $out)" [ "$rc $(published 3.2026.12.30)" = "0 def2 def2 true" ]
before=$(cat "$FAKE_GITHUB"); rc=0; out=$(FAKE_GH_FAIL=1 github_release 3.2026.12.31 abc1) || rc=$?
check "when GitHub cannot be asked it is red (rc $rc: $out)" [ "$rc $(cat "$FAKE_GITHUB")" = "1 $before" ]

echo ""; echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
