#!/bin/bash
# End-to-end suite of thecore-workspace (spec #76): the tool driven as a user
# drives it, inside containers of the locally built dev image, checking what the
# user sees (files on disk, git state, help text, databases).
# Usage: bash test/workspace-tool.sh
#   DEV_IMAGE=<tag>  use an already built dev image instead of building Dockerfile.dev
#   DOCKER="sudo docker" or a plain daemon; without one the suite is skipped.
# Each later command (#88-#91) adds its own section below.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else fail "$desc"; fi; }
finish() { echo; echo "$PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]; }

if [ -n "${DOCKER:-}" ]; then read -r -a DOCKER <<< "$DOCKER"
elif docker info > /dev/null 2>&1; then DOCKER=(docker)
elif sudo -n docker info > /dev/null 2>&1; then DOCKER=(sudo -n docker)
else DOCKER=(); fi
if [ "${#DOCKER[@]}" -eq 0 ] || ! "${DOCKER[@]}" info > /dev/null 2>&1; then
  echo "SKIP: no docker daemon"; finish; exit
fi

# Mounted at its own path in the containers, so it must be a host path.
WORK=$(mktemp -d)
TAGS=() CONTAINERS=() NETWORKS=()
cleanup() {
  local x
  for x in "${CONTAINERS[@]}"; do "${DOCKER[@]}" rm -f "$x" > /dev/null 2>&1 || true; done
  for x in "${NETWORKS[@]}"; do "${DOCKER[@]}" network rm "$x" > /dev/null 2>&1 || true; done
  for x in "${TAGS[@]}"; do "${DOCKER[@]}" rmi -f "$x" > /dev/null 2>&1 || true; done
  rm -rf "$WORK" 2> /dev/null || true
}
trap cleanup EXIT

# ── the dev image ─────────────────────────────────────────────────────────────
if [ -n "${DEV_IMAGE:-}" ]; then
  DEV=$DEV_IMAGE
else
  DEV=thecore-test/workspace-tool-dev:$$; TAGS+=("$DEV")
  CTX=$WORK/ctx; mkdir -p "$CTX"
  git ls-files -z --cached --others --exclude-standard | grep -zv '^submodules/' | xargs -0 cp --parents -t "$CTX"
  mkdir -p "$CTX/build"
  [ -f build/thecore-version.txt ] && cp build/thecore-version.txt "$CTX/build/" || echo 0.0.0 > "$CTX/build/thecore-version.txt"
  echo "building the dev image (Dockerfile.dev)..."
  if ! DOCKER_BUILDKIT=1 "${DOCKER[@]}" build -q -f "$CTX/Dockerfile.dev" --build-arg THECORE_IMAGE_VERSION=3.2099.1.2 \
    -t "$DEV" "$CTX" > "$WORK/dev-build.log" 2>&1; then
    fail "the dev image builds: $(tail -20 "$WORK/dev-build.log")"; finish; exit 1
  fi
fi
IMAGE_VERSION=$("${DOCKER[@]}" run --rm "$DEV" thecore-workspace --version)
echo "thecore-workspace in $DEV reports version $IMAGE_VERSION"

# The tool as a developer runs it: the dev image, as themselves, in folder $1
# (mounted at its own path), with their git identity. Extra docker run options
# go in the TW_OPTS array.
TW_OPTS=()
GIT_ID=(-e GIT_AUTHOR_NAME="Test Dev" -e GIT_AUTHOR_EMAIL=dev@example.test)
tw_in() {
  local dir=$1; shift
  "${DOCKER[@]}" run --rm -i --user "$(id -u):$(id -g)" -v "$WORK:$WORK" -w "$dir" "${GIT_ID[@]}" \
    "${TW_OPTS[@]}" "$DEV" thecore-workspace "$@" < /dev/null
}
tw() { tw_in "$WORK" "$@"; }

# ── lint ──────────────────────────────────────────────────────────────────────
echo "=== rubocop ==="
# The dev image has no global rubocop (each repo brings its own): a pinned one,
# from rubygems.org, in the throwaway container.
RUBOCOP_VERSION=1.93.0
rc=0; out=$("${DOCKER[@]}" run --rm -i -v "$REPO/workspace-tool:/tool:ro" -w /tool -e RUBOCOP_CACHE_ROOT=/tmp "$DEV" \
  bash -c "gem install --no-document --silent rubocop -v $RUBOCOP_VERSION > /dev/null && rubocop _${RUBOCOP_VERSION}_ --format simple" \
  < /dev/null 2>&1) || rc=$?
check "rubocop is clean on workspace-tool/ (rc $rc: $(grep -E '^[CWEF]:' <<< "$out" | head -5 | tr '\n' ' '))" [ "$rc" -eq 0 ]

# ── help: one command source ──────────────────────────────────────────────────
echo "=== help ==="
rc=0; out=$(tw help 2>&1) || rc=$?
check "help lists the commands and exits 0 (rc $rc)" [ "$rc" -eq 0 ]
for c in new update db help; do
  check "help lists $c" grep -qE "^  $c( |$)" <<< "$out"
done
rc=0; no_args=$(tw 2>&1) || rc=$?
check "with no command it prints the same overview and exits 0 (rc $rc)" bash -c '[ "$0" -eq 0 ] && [ "$1" = "$2" ]' "$rc" "$no_args" "$out"
rc=0; new_help=$(tw help new 2>&1) || rc=$?
check "help new: usage, intent, when to use, skill flows (rc $rc)" \
  bash -c '[ "$0" -eq 0 ] && grep -q "^Usage: thecore-workspace new <name>" <<< "$1" && grep -qi "^When to use" <<< "$1" && grep -qi "^Skill flows" <<< "$1"' "$rc" "$new_help"
check "new --help is help new" [ "$(tw new --help 2>&1)" = "$new_help" ]
check "help db names its four actions" bash -c 'for a in create drop reset prune; do grep -qw "$a" <<< "$0" || exit 1; done' "$(tw help db 2>&1)"
rc=0; out=$(tw help no-such-command 2>&1) || rc=$?
check "help on an unknown command fails naming it (rc $rc)" bash -c '[ "$0" -ne 0 ] && grep -q no-such-command <<< "$1"' "$rc" "$out"
rc=0; out=$(tw no-such-command 2>&1) || rc=$?
check "an unknown command fails with exit 2, pointing at help (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -q "thecore-workspace help" <<< "$1"' "$rc" "$out"
check "--version prints the image's version" bash -c '[[ "$0" =~ ^3\. ]]' "$IMAGE_VERSION"
md=$(tw help --markdown)

# ── new ───────────────────────────────────────────────────────────────────────
echo "=== new ==="
rc=0; out=$(tw new 2>&1) || rc=$?
check "new with no name fails with a usage line (rc $rc)" bash -c '[ "$0" -ne 0 ] && grep -qi usage <<< "$1"' "$rc" "$out"
rc=0; tw new "Not A Name" > /dev/null 2>&1 || rc=$?
check "a name that is not a compose project name is refused, nothing written (rc $rc)" \
  bash -c '[ "$0" -ne 0 ] && [ ! -e "$1/Not A Name" ]' "$rc" "$WORK"
mkdir -p "$WORK/taken" && touch "$WORK/taken/file"
rc=0; out=$(tw new taken 2>&1) || rc=$?
check "an existing non-empty folder is refused (rc $rc)" bash -c '[ "$0" -ne 0 ] && [ ! -e "$1/taken/.git" ] && grep -q taken <<< "$2"' "$rc" "$WORK" "$out"

rc=0; out=$(tw new ws-one 2>&1) || rc=$?
WS=$WORK/ws-one
check "new ws-one succeeds (rc $rc: $out)" [ "$rc" -eq 0 ]
G=(git -C "$WS")
check "it is a git repo on release/3" [ "$("${G[@]}" symbolic-ref --short HEAD 2> /dev/null)" = release/3 ]
check "with exactly one commit" [ "$("${G[@]}" rev-list --count HEAD 2> /dev/null)" = 1 ]
check "the commit is the developer's" [ "$("${G[@]}" log -1 --format='%an <%ae>|%cn' 2> /dev/null)" = "Test Dev <dev@example.test>|Test Dev" ]
check "the commit is a conventional one naming the version" \
  bash -c '[[ "$0" == "chore(workspace): "* ]] && [[ "$0" == *"$1"* ]]' "$("${G[@]}" log -1 --format=%s 2> /dev/null)" "$IMAGE_VERSION"
check "the working tree is clean" [ -z "$("${G[@]}" status --porcelain 2> /dev/null)" ]
for f in CLAUDE.md .devcontainer/devcontainer.json .devcontainer/docker-compose.yml WORKSPACE.md .gitignore docs/guide/rules/secrets.md; do
  check "renders $f, committed" bash -c '[ -s "$0/$1" ] && git -C "$0" ls-files --error-unmatch "$1" > /dev/null 2>&1' "$WS" "$f"
done
check "the compose project is the Workspace's name" grep -qx "name: ws-one" "$WS/.devcontainer/docker-compose.yml"
check "files are the developer's on the host" [ "$(stat -c %u:%g "$WS/CLAUDE.md")" = "$(id -u):$(id -g)" ]

STAMP=$WS/.thecore-workspace-stamp.json
check "the version stamp is committed" bash -c '"$@" > /dev/null 2>&1' _ "${G[@]}" ls-files --error-unmatch .thecore-workspace-stamp.json
# the stamp read with the image's Ruby (the host may have none)
stamp() { "${DOCKER[@]}" run --rm -i -v "$WORK:$WORK" "$DEV" ruby -rjson -e "s = JSON.parse(File.read('$STAMP')); $1" < /dev/null; }
check "the stamp records the image's version" [ "$(stamp 'puts s["thecore_devcontainer"]')" = "$IMAGE_VERSION" ]
check "the stamp records the name and the major" [ "$(stamp 'puts s["name"], s["major"]' | tr '\n' ' ')" = "ws-one 3 " ]
mapfile -t STAMPED < <(stamp 'puts s["files"].keys')
check "the stamp lists generated files (${#STAMPED[@]})" [ "${#STAMPED[@]}" -gt 5 ]
for f in CLAUDE.md .devcontainer/devcontainer.json .devcontainer/Dockerfile .devcontainer/host-identity.sh docs/guide/rules/secrets.md; do
  check "the stamp lists $f" bash -c 'printf "%s\n" "${@:1}" | grep -qx "$0"' "$f" "${STAMPED[@]}"
done
for f in WORKSPACE.md GLOSSARY.md .gitignore .devcontainer/.env .thecore-workspace-stamp.json; do
  check "the stamp does not list $f (not generated)" bash -c '! printf "%s\n" "${@:1}" | grep -qx "$0"' "$f" "${STAMPED[@]}"
done
check "every generated file on disk is in the stamp" bash -c '
  cd "$0" && diff <({ find .devcontainer docs/guide -type f ! -name .env; echo CLAUDE.md; } | sed "s|^\./||" | sort) <(printf "%s\n" "${@:1}" | sort)' "$WS" "${STAMPED[@]}"
check "each stamped checksum is the file's sha256" bash -c '
  cd "$0" && while IFS=" " read -r sum f; do [ "$(sha256sum "$f" | cut -d" " -f1)" = "$sum" ] || { echo "$f"; exit 1; }; done' "$WS" \
  < <(stamp 's["files"].each { |f, sum| puts "#{sum} #{f}" }')

# the CLAUDE.md command section and help: one source
section=$(sed -n '/^<!-- BEGIN thecore-workspace commands/,/^<!-- END thecore-workspace commands/p' "$WS/CLAUDE.md" | sed '1d;$d')
check "CLAUDE.md's command section is help --markdown" [ "$section" = "$md" ]
check "no placeholder is left in CLAUDE.md" bash -c '! grep -qE "\{\{[A-Z_]+\}\}" "$0" && ! grep -q "once the tool provides them" "$0"' "$WS/CLAUDE.md"
while IFS= read -r line; do
  c=$(awk '{print $1}' <<< "$line"); intent=$(sed -E 's/^  [a-z-]+ +//' <<< "$line")
  check "CLAUDE.md documents $c with help's intent" bash -c 'grep -qF "thecore-workspace $1" <<< "$0" && grep -qF "$2" <<< "$0"' "$section" "$c" "$intent"
done < <(tw help | grep -E '^  [a-z]')
check "CLAUDE.md says which skill flows use the commands" grep -q '/implement' <<< "$section"
for c in new update db help; do
  check "help $c's skill flows line is in CLAUDE.md" \
    bash -c 'f=$(sed -n "s/^Skill flows: //p" <<< "$1"); [ -n "$f" ] && grep -qF "$f" <<< "$0"' "$section" "$(tw help "$c")"
done

# ── bootstrap: the documented one-liner ───────────────────────────────────────
echo "=== bootstrap ==="
# The README's one-liner, with the image it names replaced by the one under test.
ONE_LINER=$(sed -n 's/^\(docker run .*thecore-workspace new \)my-workspace$/\1/p' README.md)
check "the README gives the bootstrap one-liner" [ -n "$ONE_LINER" ]
mkdir -p "$WORK/boot" "$WORK/boot-home"
printf '[user]\n\tname = Boot Dev\n\temail = boot@example.test\n' > "$WORK/boot-home/.gitconfig"
rc=0; (cd "$WORK/boot" && export HOME=$WORK/boot-home \
  && eval "${ONE_LINER//gabrieletassoni\/vscode-devcontainers-thecore:3/$DEV} boot-ws" > "$WORK/boot.log" 2>&1) || rc=$?
check "the one-liner creates a Workspace from an empty folder (rc $rc: $(tail -3 "$WORK/boot.log" | tr '\n' ' '))" \
  bash -c '[ "$0" -eq 0 ] && [ -f "$1/CLAUDE.md" ] && [ -f "$1/.thecore-workspace-stamp.json" ]' "$rc" "$WORK/boot/boot-ws"
check "its files are the host user's" [ "$(stat -c %u:%g "$WORK/boot/boot-ws/WORKSPACE.md" 2> /dev/null)" = "$(id -u):$(id -g)" ]
check "its first commit is the host's git identity" [ "$(git -C "$WORK/boot/boot-ws" log -1 --format='%an <%ae>' 2> /dev/null)" = "Boot Dev <boot@example.test>" ]
check "its first commit is on release/3" [ "$(git -C "$WORK/boot/boot-ws" log -1 --format=%D 2> /dev/null)" = "HEAD -> release/3" ]
GIT_ID=()
rc=0; out=$(TW_OPTS=(-e HOME=/nonexistent); tw new no-identity 2>&1) || rc=$?
check "without a git identity new fails saying how to give one, leaving nothing (rc $rc)" \
  bash -c '[ "$0" -ne 0 ] && grep -q GIT_AUTHOR_NAME <<< "$1" && [ ! -e "$2/no-identity" ]' "$rc" "$out" "$WORK"
GIT_ID=(-e GIT_AUTHOR_NAME="Test Dev" -e GIT_AUTHOR_EMAIL=dev@example.test)

# ── db ────────────────────────────────────────────────────────────────────────
echo "=== db ==="
NET=tw-tool-$$; "${DOCKER[@]}" network create "$NET" > /dev/null; NETWORKS+=("$NET")
PG=tw-tool-db-$$
PG_IMAGE=$(sed -n 's/^ *image: \(postgres:[^ ]*\).*/\1/p' workspace-template/generated/.devcontainer/docker-compose.yml)
"${DOCKER[@]}" run -d --name "$PG" --network "$NET" --network-alias db -e POSTGRES_HOST_AUTH_METHOD=trust "$PG_IMAGE" > /dev/null
CONTAINERS+=("$PG")
for _ in $(seq 60); do "${DOCKER[@]}" exec "$PG" pg_isready -U postgres -h 127.0.0.1 > /dev/null 2>&1 && break; sleep 1; done
TW_OPTS=(--network "$NET" -e PGHOST=db -e PGUSER=postgres)
dbs() { "${DOCKER[@]}" exec "$PG" psql -U postgres -XtA -c "select datname from pg_database order by 1" | tr '\n' ' '; }
mkdir -p "$WS/apps/shop-app/config"
rc=0; out=$(tw_in "$WS/apps/shop-app/config" db create 2>&1) || rc=$?
check "db create in an app creates its _dev and _test (rc $rc: $out)" \
  bash -c '[ "$0" -eq 0 ] && [[ " $1 " == *" shop_app_dev "* ]] && [[ " $1 " == *" shop_app_test "* ]]' "$rc" "$(dbs)"
check "db create passes the DB script's output through" grep -q "created shop_app_dev" <<< "$out"
rc=0; tw_in "$WS" db drop apps/shop-app > /dev/null 2>&1 || rc=$?
check "db drop <folder> drops them (rc $rc)" bash -c '[ "$0" -eq 0 ] && [[ " $1 " != *" shop_app_"* ]]' "$rc" "$(dbs)"
rc=0; out=$(tw_in "$WS" db create 2>&1) || rc=$?
check "db create at the umbrella root fails with the script's own message (rc $rc)" \
  bash -c '[ "$0" -ne 0 ] && grep -q "not inside an app" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS" db frobnicate 2>&1) || rc=$?
check "an unknown db action fails with the script's usage line and exit code 2 (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -qi usage <<< "$1"' "$rc" "$out"
TW_OPTS=()

# ── update ────────────────────────────────────────────────────────────────────
echo "=== update ==="
# Two dev image "versions", only ever local: the image under test re-tagged as
# <repo>:<its version>, and a next one built on it whose template differs (a
# changed devcontainer.json, a new guide page, a removed one). The tool inside
# runs `docker run` against the host daemon, so it gets the socket.
SOCK=/var/run/docker.sock
if [ ! -S "$SOCK" ]; then
  echo "SKIP update: no $SOCK to give the tool"
else
  UP_REPO=thecore-test/workspace-tool-update-$$
  UP_OLD=$IMAGE_VERSION; UP_NEXT=3.2099.12.30; UP_LATEST=3.2099.12.31
  UP_DEV=$DEV
  # A dev image built on a published thecore-common older than #79 has no Docker
  # CLI: the section adds the official one (test only; the real image has it).
  if ! "${DOCKER[@]}" run --rm "$DEV" bash -c 'command -v docker' > /dev/null 2>&1; then
    UP_DEV=$UP_REPO:with-cli; TAGS+=("$UP_DEV")
    mkdir -p "$WORK/cli-ctx"
    printf 'ARG BASE\nFROM docker:27-cli AS cli\nFROM ${BASE}\nCOPY --from=cli /usr/local/bin/docker /usr/local/bin/docker\n' > "$WORK/cli-ctx/Dockerfile"
    "${DOCKER[@]}" build -q --build-arg BASE="$DEV" -t "$UP_DEV" "$WORK/cli-ctx" > /dev/null
  fi
  "${DOCKER[@]}" tag "$UP_DEV" "$UP_REPO:$UP_OLD"; TAGS+=("$UP_REPO:$UP_OLD")
  mkdir -p "$WORK/next-ctx"
  cat > "$WORK/next-ctx/Dockerfile" <<'DOCKERFILE'
ARG BASE
FROM ${BASE}
USER root
RUN printf '// next version marker\n' >> /usr/share/thecore/workspace-template/generated/.devcontainer/devcontainer.json \
    && printf '# A rule page new in the next version\n' > /usr/share/thecore/workspace-guide/rules/next-version-rule.md \
    && rm /usr/share/thecore/workspace-guide/rules/secrets.md \
    && echo 3.2099.12.30 > /usr/share/thecore/workspace-tool/VERSION
DOCKERFILE
  if ! "${DOCKER[@]}" build -q --build-arg BASE="$UP_DEV" -t "$UP_REPO:$UP_NEXT" "$WORK/next-ctx" > "$WORK/next-build.log" 2>&1; then
    fail "the next-version image builds: $(tail -5 "$WORK/next-build.log")"
  fi
  TAGS+=("$UP_REPO:$UP_NEXT")
  "${DOCKER[@]}" tag "$UP_REPO:$UP_NEXT" "$UP_REPO:$UP_LATEST"; TAGS+=("$UP_REPO:$UP_LATEST")
  # The published tag list, as the registry's API returns it (Docker Hub v2):
  # floating tags and other majors are not candidates.
  cat > "$WORK/tags.json" <<JSON
{"count": 7, "next": null, "results": [
  {"name": "latest"}, {"name": "3"}, {"name": "$UP_LATEST"}, {"name": "4.2100.1.1"},
  {"name": "$UP_NEXT"}, {"name": "$UP_OLD"}, {"name": "2.2099.12.31"}]}
JSON
  TW_OPTS=(-v "$SOCK:$SOCK" --group-add "$(stat -c %g "$SOCK")"
    -e THECORE_WORKSPACE_DEV_IMAGE="$UP_REPO" -e THECORE_WORKSPACE_TAGS_URL="$WORK/tags.json")

  DEV_SAVED=$DEV; DEV=$UP_DEV
  tw new ws-up > /dev/null 2>&1
  UWS=$WORK/ws-up; UG=(git -C "$UWS")
  printf 'HOST_USER=me\n' > "$UWS/.devcontainer/.env"
  printf '\nOur own notes.\n' >> "$UWS/WORKSPACE.md"
  "${UG[@]}" add WORKSPACE.md && "${UG[@]}" -c user.name=T -c user.email=t@example.test commit -qm "docs: our notes"
  mkdir -p "$UWS/apps" && printf 'staged, not part of update\n' > "$UWS/apps/staged.txt" && "${UG[@]}" add apps/staged.txt
  owned_before=$(cd "$UWS" && sha256sum WORKSPACE.md GLOSSARY.md WORKSPACE.compose.yml WORKSPACE.packages .devcontainer/.env)
  head_before=$("${UG[@]}" rev-parse HEAD)
  ustamp() { "${DOCKER[@]}" run --rm -i -v "$WORK:$WORK" "$DEV" ruby -rjson -e "s = JSON.parse(File.read('$UWS/.thecore-workspace-stamp.json')); $1" < /dev/null; }

  rc=0; out=$(tw_in "$UWS/apps" update --to "$UP_NEXT" 2>&1) || rc=$?
  check "update --to $UP_NEXT from a subfolder succeeds (rc $rc: $(tail -3 <<< "$out" | tr '\n' ' '))" [ "$rc" -eq 0 ]
  check "the derived Dockerfile's FROM is pinned to that exact version" \
    grep -qx "ARG DEV_IMAGE=$UP_REPO:$UP_NEXT" "$UWS/.devcontainer/Dockerfile"
  check "so is the dev image compose passes to it" grep -qF -- "-$UP_REPO:$UP_NEXT}" "$UWS/.devcontainer/docker-compose.yml"
  check "the generated files come from that version's template" grep -q "next version marker" "$UWS/.devcontainer/devcontainer.json"
  check "a generated file new in that version is written" [ -f "$UWS/docs/guide/rules/next-version-rule.md" ]
  check "a generated file that version no longer has is removed" [ ! -e "$UWS/docs/guide/rules/secrets.md" ]
  check "the Workspace-owned files and .devcontainer/.env are untouched" \
    [ "$(cd "$UWS" && sha256sum WORKSPACE.md GLOSSARY.md WORKSPACE.compose.yml WORKSPACE.packages .devcontainer/.env)" = "$owned_before" ]
  check "the stamp records $UP_NEXT" [ "$(ustamp 'puts s["thecore_devcontainer"]')" = "$UP_NEXT" ]
  check "the stamp lists the new file, not the removed one" \
    bash -c 'grep -qx docs/guide/rules/next-version-rule.md <<< "$0" && ! grep -qx docs/guide/rules/secrets.md <<< "$0"' "$(ustamp 'puts s["files"].keys')"
  check "each stamped checksum is the updated file's sha256" bash -c '
    cd "$0" && while IFS=" " read -r sum f; do [ "$(sha256sum "$f" | cut -d" " -f1)" = "$sum" ] || { echo "$f"; exit 1; }; done' "$UWS" \
    < <(ustamp 's["files"].each { |f, sum| puts "#{sum} #{f}" }')
  check "it prints the rebuild instruction" grep -qi "rebuild" <<< "$out"
  check "it made one commit on top" [ "$("${UG[@]}" rev-list --count "$head_before..HEAD")" = 1 ]
  check "the commit is the developer's, conventional, naming the version" \
    bash -c '[ "$0" = "Test Dev|chore(workspace): update generated files to thecore_devcontainer $1" ]' \
    "$("${UG[@]}" log -1 --format='%an|%s')" "$UP_NEXT"
  check "the commit holds the update and nothing staged before it" \
    bash -c '! grep -qx apps/staged.txt <<< "$0" && grep -qx .thecore-workspace-stamp.json <<< "$0" && grep -qx docs/guide/rules/secrets.md <<< "$0"' \
    "$("${UG[@]}" show --name-only --format= HEAD)"
  check "what was staged before is still staged, everything else committed" \
    [ "$("${UG[@]}" status --porcelain)" = "A  apps/staged.txt" ]

  rc=0; out=$(tw_in "$UWS" update 2>&1) || rc=$?
  check "update with no --to takes the latest published version of the major (rc $rc: $(tail -2 <<< "$out" | tr '\n' ' '))" \
    bash -c '[ "$0" -eq 0 ] && grep -qx "ARG DEV_IMAGE=$1" "$2/.devcontainer/Dockerfile"' "$rc" "$UP_REPO:$UP_LATEST" "$UWS"
  check "and stamps it" [ "$(ustamp 'puts s["thecore_devcontainer"]')" = "$UP_LATEST" ]
  head_before=$("${UG[@]}" rev-parse HEAD)
  rc=0; out=$(tw_in "$UWS" update 2>&1) || rc=$?
  check "updating to the version it is at changes and commits nothing (rc $rc: $out)" \
    bash -c '[ "$0" -eq 0 ] && [ "$1" = "$2" ] && grep -qi "already" <<< "$3"' "$rc" "$("${UG[@]}" rev-parse HEAD)" "$head_before" "$out"

  # hand edits: refused, naming the file, nothing written
  printf '// my edit\n' >> "$UWS/.devcontainer/devcontainer.json"
  rm -f "$UWS/docs/guide/rules/next-version-rule.md"
  before=$(cd "$UWS" && "${UG[@]}" status --porcelain && cat .devcontainer/Dockerfile .thecore-workspace-stamp.json)
  rc=0; out=$(tw_in "$UWS" update --to "$UP_NEXT" 2>&1) || rc=$?
  check "after a hand edit update refuses (rc $rc)" [ "$rc" -eq 1 ]
  check "naming the edited file" grep -qF .devcontainer/devcontainer.json <<< "$out"
  check "and the removed one" grep -qF docs/guide/rules/next-version-rule.md <<< "$out"
  check "and changes nothing" [ "$(cd "$UWS" && "${UG[@]}" status --porcelain && cat .devcontainer/Dockerfile .thecore-workspace-stamp.json)" = "$before" ]
  rc=0; tw_in "$UWS" update --force > /dev/null 2>&1 || rc=$?
  check "there is no force flag (usage error, rc $rc)" [ "$rc" -eq 2 ]
  "${UG[@]}" checkout -q -- .devcontainer docs/guide 2> /dev/null || true

  rc=0; out=$(tw_in "$UWS" update --to 4.2100.1.1 2>&1) || rc=$?
  check "a version of another major is refused (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -qi major <<< "$1"' "$rc" "$out"
  rc=0; out=$(tw_in "$UWS" update --to not-a-version 2>&1) || rc=$?
  check "a malformed version is a usage error (rc $rc)" [ "$rc" -eq 2 ]
  rc=0; out=$(tw_in "$WORK" update 2>&1) || rc=$?
  check "outside a Workspace update fails saying so (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -qi stamp <<< "$1"' "$rc" "$out"
  TW_OPTS=(); DEV=$DEV_SAVED
fi

finish
