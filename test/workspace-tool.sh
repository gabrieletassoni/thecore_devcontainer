#!/bin/bash
# End-to-end suite of thecore-workspace (spec #76): the tool driven as a user
# drives it, inside containers of the locally built dev image, checking what the
# user sees (files on disk, git state, help text, databases).
# Usage: bash test/workspace-tool.sh
#   DEV_IMAGE=<tag>  use an already built dev image instead of building Dockerfile.dev
#   DOCKER="sudo docker" or a plain daemon; without one the suite is skipped.
# Each command has its own section below.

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
  # a thecore_generators version not on rubygems.org yet: the gem bin/thecore-generators-gem built
  cp build/thecore_generators-*.gem "$CTX/build/" 2> /dev/null || true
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
# A pinned rubocop, from rubygems.org in the throwaway container unless it is
# the one the image has for the generators.
RUBOCOP_VERSION=1.93.0
rc=0; out=$("${DOCKER[@]}" run --rm -i -v "$REPO/workspace-tool:/tool:ro" -w /tool -e RUBOCOP_CACHE_ROOT=/tmp "$DEV" \
  bash -c "gem install --no-document --silent --conservative rubocop -v $RUBOCOP_VERSION > /dev/null && rubocop _${RUBOCOP_VERSION}_ --format simple" \
  < /dev/null 2>&1) || rc=$?
check "rubocop is clean on workspace-tool/ (rc $rc: $(grep -E '^[CWEF]:' <<< "$out" | head -5 | tr '\n' ' '))" [ "$rc" -eq 0 ]

# ── help: one command source ──────────────────────────────────────────────────
echo "=== help ==="
rc=0; out=$(tw help 2>&1) || rc=$?
check "help lists the commands and exits 0 (rc $rc)" [ "$rc" -eq 0 ]
for c in new add-app add-atom add-companion sync status update link unlink test db help; do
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
  c=$(awk '{print $1}' <<< "$line"); intent=$(sed -E 's/^  [a-z-]+ +//; s/</\\</g' <<< "$line")
  check "CLAUDE.md documents $c with help's intent" bash -c 'grep -qF "thecore-workspace $1" <<< "$0" && grep -qF "$2" <<< "$0"' "$section" "$c" "$intent"
done < <(tw help | grep -E '^  [a-z]')
check "CLAUDE.md says which skill flows use the commands" grep -q '/implement' <<< "$section"
for c in new add-app add-atom add-companion sync status update link unlink test db help; do
  check "help $c's skill flows line is in CLAUDE.md" \
    bash -c 'f=$(sed -n "s/^Skill flows: //p" <<< "$1" | sed "s/</\\\\</g"); [ -n "$f" ] && grep -qF "$f" <<< "$0"' "$section" "$(tw help "$c")"
done

# the devcontainer's image: pinned when the tool comes from a published version
# (update's own rule), the major's floating tag from a local build or a checkout
for v in 3.2099.5.6:3.2099.5.6 3.0.0.0-local:3 3.0.0.0-images-test-1:3; do
  mkdir -p "$WORK/versions" && echo "${v%%:*}" > "$WORK/versions/VERSION"
  rc=0; out=$(TW_OPTS=(-v "$WORK/versions/VERSION:/usr/share/thecore/workspace-tool/VERSION:ro"); tw new "ws-pin-${v//[.:]/-}" 2>&1) || rc=$?
  check "new from ${v%%:*} puts the devcontainer on the dev image's tag ${v##*:}, committed and stamped (rc $rc)" bash -c '
    cd "$0" && grep -qx "ARG DEV_IMAGE=gabrieletassoni/vscode-devcontainers-thecore:$1" .devcontainer/Dockerfile &&
    grep -qF -- "-gabrieletassoni/vscode-devcontainers-thecore:$1}" .devcontainer/docker-compose.yml && [ -z "$(git status --porcelain)" ] &&
    grep -q "$(sha256sum .devcontainer/Dockerfile | cut -d" " -f1)" .thecore-workspace-stamp.json' "$WORK/ws-pin-${v//[.:]/-}" "${v##*:}"
done
echo images-test-1 > "$WORK/versions/VERSION"
rc=0; out=$(TW_OPTS=(-v "$WORK/versions/VERSION:/usr/share/thecore/workspace-tool/VERSION:ro"); tw new ws-nomajor 2>&1) || rc=$?
check "an image whose version names no major is refused, not taken for Thecore 0 (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "names no Thecore major" <<< "$1" && [ ! -e "$2/ws-nomajor" ]' "$rc" "$out" "$WORK"
# test --all where nothing is checked out: said, counted, and no failure
mkdir -p "$WORK/ws-one/apps/not-there"
rc=0; out=$(tw_in "$WS" test --all 2>&1) || rc=$?
check "test --all ends with how many repos were not run, exit 0 (rc $rc: $(tail -1 <<< "$out"))" \
  bash -c '[ "$0" -eq 0 ] && grep -qE "^apps/not-there +not run" <<< "$1" && [[ "$(tail -1 <<< "$1")" == "1 of 1 not run"* ]]' "$rc" "$out"
rmdir "$WORK/ws-one/apps/not-there"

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
for a in create drop reset prune; do
  rc=0; out=$(TW_OPTS=(-e PGHOST=127.0.0.1 -e PGUSER=postgres); tw_in "$WS/apps/shop-app" db "$a" 2>&1) || rc=$?
  check "db $a with Postgres unreachable fails, with psql's message (rc $rc)" bash -c '[ "$0" -ne 0 ] && grep -q "127.0.0.1" <<< "$1"' "$rc" "$out"
done
rc=0; out=$(tw_in "$WS" db create 2>&1) || rc=$?
check "db create at the umbrella root fails with the script's own message (rc $rc)" \
  bash -c '[ "$0" -ne 0 ] && grep -q "not inside an app" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS" db frobnicate 2>&1) || rc=$?
check "an unknown db action fails with the script's usage line and exit code 2 (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -qi usage <<< "$1"' "$rc" "$out"
TW_OPTS=()

# ── new with a forge (#91) ────────────────────────────────────────────────────
echo "=== new with a forge ==="
# No real forge is touched: fake gh and glab (test/fixtures/fake-forge) come
# first on PATH, record every call in $FORGES/calls.jsonl and hand out local
# bare repos as clone URLs.
FORGES=$WORK/forges; mkdir -p "$FORGES"
for f in github:gh gitlab:glab; do
  rc=0; out=$(tw new ws-bare --forge "${f%%:*}" --owner x 2>&1) || rc=$?
  check "in the bare dev image, which has no ${f##*:}, new --forge ${f%%:*} says so and what to do, nothing written (rc $rc)" \
    bash -c '[ "$0" -eq 1 ] && grep -q "^thecore-workspace: $1 is not installed here" <<< "$2" && grep -q "inside an open Workspace" <<< "$2" && [ ! -e "$3/ws-bare" ]' \
    "$rc" "${f##*:}" "$out" "$WORK"
done
IMAGE_PATH=$("${DOCKER[@]}" run --rm "$DEV" printenv PATH)
FORGE_OPTS=(-v "$REPO/test/fixtures/fake-forge:/fake-forge:ro" -e "PATH=/fake-forge:$IMAGE_PATH" -e "FAKE_FORGE_ROOT=$FORGES")
TW_OPTS=("${FORGE_OPTS[@]}")
# forge_q '<ruby expression>': evaluated over calls (the recorded calls, as
# hashes: cli host method endpoint body), printed; calls_of(cli) are one tool's.
forge_q() {
  "${DOCKER[@]}" run --rm -i -v "$WORK:$WORK" "$DEV" ruby -rjson -e "
    calls = File.exist?('$FORGES/calls.jsonl') ? File.readlines('$FORGES/calls.jsonl').map { |l| JSON.parse(l) } : []
    puts($1)" < /dev/null
}
reset_calls() { rm -f "$FORGES/calls.jsonl"; }
# the bare repo a fake forge created
gh_bare=$FORGES/github/test-dev/ws-gh.git

reset_calls
rc=0; out=$(tw new ws-gh --forge github --owner test-dev 2>&1) || rc=$?
check "new ws-gh --forge github --owner test-dev succeeds (rc $rc: $out)" [ "$rc" -eq 0 ]
check "it creates the repo under the authenticated user, private" \
  [ "$(forge_q 'calls.select { |c| c["cli"] == "gh" && c["method"] == "POST" && c["endpoint"] == "user/repos" }.map { |c| [c["body"]["name"], c["body"]["private"]].join(" ") }.join(",")')" = "ws-gh true" ]
check "the forge's repo has release/3 at the Workspace's commit" \
  [ "$(git -C "$gh_bare" rev-parse release/3 2> /dev/null)" = "$(git -C "$WORK/ws-gh" rev-parse HEAD 2> /dev/null)" ]
check "origin is the forge's repo and release/3 tracks it" \
  [ "$(git -C "$WORK/ws-gh" remote get-url origin 2> /dev/null)|$(git -C "$WORK/ws-gh" rev-parse --abbrev-ref '@{u}' 2> /dev/null)" = "$gh_bare|origin/release/3" ]
check "the default branch is set to release/3 after the push" \
  [ "$(forge_q 'calls.select { |c| c["method"] == "PATCH" && c["endpoint"] == "repos/test-dev/ws-gh" }.map { |c| c["body"]["default_branch"] }.compact.join(",")')" = release/3 ]
# the rulesets, by what they protect
rules() { forge_q "calls.select { |c| c['endpoint'] == 'repos/test-dev/ws-gh/rulesets' }.map { |c| c['body'] }.$1"; }
check "release/3 can be neither force-pushed nor deleted, by anyone" \
  [ "$(rules 'select { |r| r["target"] == "branch" && r["conditions"]["ref_name"]["include"] == ["refs/heads/release/3"] && r["enforcement"] == "active" && (r["bypass_actors"] || []).empty? }.map { |r| r["rules"].map { |x| x["type"] }.sort }.inspect')" = '[["deletion", "non_fast_forward"]]' ]
check "release/3 changes go through pull requests with no approvals" \
  [ "$(rules 'flat_map { |r| r["target"] == "branch" ? r["rules"] : [] }.select { |x| x["type"] == "pull_request" }.map { |x| x["parameters"]["required_approving_review_count"] }.inspect')" = "[0]" ]
check "the umbrella lets Maintainers and admins push to release/3 directly (sync)" \
  [ "$(rules 'select { |r| r["rules"].any? { |x| x["type"] == "pull_request" } }.flat_map { |r| r["bypass_actors"] }.map { |a| [a["actor_type"], a["actor_id"], a["bypass_mode"]].join(":") }.sort.join(" ")')" = "RepositoryRole:2:always RepositoryRole:5:always" ]
check "the umbrella requires no status check (it has no pipeline)" \
  [ "$(rules 'flat_map { |r| r["rules"] }.count { |x| x["type"] == "required_status_checks" }')" = 0 ]
check "stable tags are protected and rc tags left free" \
  [ "$(rules 'select { |r| r["target"] == "tag" }.map { |r| r["conditions"]["ref_name"].values_at("include", "exclude") }.uniq.inspect')" = '[[["refs/tags/[0-9]*.[0-9]*.[0-9]*"], ["refs/tags/*-rc.*"]]]' ]
check "stable tags can be neither moved nor deleted, and only Maintainers and admins create them" \
  bash -c '[ "$0" = "[\"creation\", \"deletion\", \"non_fast_forward\", \"update\"]" ] && [ "$1" = "[\"creation\"]" ]' \
  "$(rules 'select { |r| r["target"] == "tag" }.flat_map { |r| r["rules"].map { |x| x["type"] } }.sort.inspect')" \
  "$(rules 'select { |r| r["target"] == "tag" && !(r["bypass_actors"] || []).empty? }.flat_map { |r| r["rules"].map { |x| x["type"] } }.inspect')"
check "secret scanning and push protection are turned on" \
  [ "$(forge_q 'calls.map { |c| c["body"] && c["body"]["security_and_analysis"] }.compact.map { |s| [s["secret_scanning"]["status"], s["secret_scanning_push_protection"]["status"]].join(" ") }.join(",")')" = "enabled enabled" ]
check "it makes no glab call" [ "$(forge_q 'calls.count { |c| c["cli"] == "glab" }')" = 0 ]
check "it prints the repo's page" grep -q "https://github.com/test-dev/ws-gh" <<< "$out"

reset_calls
rc=0; out=$(tw new ws-org --forge github --owner acme-org --public 2>&1) || rc=$?
check "an organisation owner gets its repo there, public with --public (rc $rc: $out)" \
  [ "$(forge_q 'calls.select { |c| c["method"] == "POST" && c["endpoint"].end_with?("/repos") }.map { |c| [c["endpoint"], c["body"]["private"]].join(" ") }.join(",")')" = "orgs/acme-org/repos false" ]

# A GitHub App's installation token (the nightly acceptance's, #104) is no user: GitHub refuses it user/*.
reset_calls
rc=0; out=$(TW_OPTS=("${FORGE_OPTS[@]}" -e FAKE_GH_AUTH=app:acme-org); tw new ws-app --forge github --owner acme-org --public 2>&1) || rc=$?
check "with a GitHub App's token an organisation of its installation gets its repo (rc $rc: $out)" \
  [ "$(forge_q 'calls.select { |c| c["method"] == "POST" && c["endpoint"].end_with?("/repos") }.map { |c| c["endpoint"] }.join(",")')" = "orgs/acme-org/repos" ]
check "set up as with a person's token: default branch, rulesets, secret scanning" \
  [ "$(forge_q 'calls.select { |c| c["endpoint"].start_with?("repos/acme-org/ws-app") }.map { |c| [c["method"], c["endpoint"]].join(" ") }.tally.map { |k, v| "#{k} #{v}" }.sort.join(",")')" = "PATCH repos/acme-org/ws-app 2,POST repos/acme-org/ws-app/rulesets 4" ]
rc=0; out=$(TW_OPTS=("${FORGE_OPTS[@]}" -e FAKE_GH_AUTH=app:acme-org); tw new ws-bad --forge github --owner missing-org --public 2>&1) || rc=$?
check "with an App's token an owner that is no organisation it sees: fails before writing anything, saying the token is an App's (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/ws-bad" ] && grep -q "missing-org" <<< "$2" && grep -q "GitHub App" <<< "$2"' "$rc" "$WORK" "$out"

reset_calls
rc=0; out=$(tw new ws-gl --owner https://gitlab.example.test/acme/tools 2>&1) || rc=$?
gl_bare=$FORGES/gitlab/gitlab.example.test/acme/tools/ws-gl.git
check "new ws-gl --owner <a GitLab group's URL> succeeds (rc $rc: $out)" [ "$rc" -eq 0 ]
check "every call goes through glab api to the URL's host" \
  [ "$(forge_q 'calls.map { |c| [c["cli"], c["host"]].join(" ") }.uniq.join(",")')" = "glab gitlab.example.test" ]
check "it looks the group up, then creates a private project in it" \
  [ "$(forge_q 'calls.select { |c| c["endpoint"].start_with?("namespaces/") || c["endpoint"] == "projects" }.map { |c| [c["method"], c["endpoint"], c["body"] && c["body"].values_at("name", "namespace_id", "visibility").join(" ")].compact.join(" ") }.join(",")')" = "GET namespaces/acme%2Ftools,POST projects ws-gl $(forge_q 'puts "acme/tools".sum') private" ]
check "it prints the project's page" grep -q "https://gitlab.example.test/acme/tools/ws-gl" <<< "$out"
check "the project has release/3 at the Workspace's commit" \
  [ "$(git -C "$gl_bare" rev-parse release/3 2> /dev/null)" = "$(git -C "$WORK/ws-gl" rev-parse HEAD 2> /dev/null)" ]
check "the default branch is release/3" \
  [ "$(forge_q 'calls.select { |c| c["method"] == "PUT" }.map { |c| c["body"]["default_branch"] }.compact.join(",")')" = release/3 ]
check "release/3 is re-protected: no force push, merges by Maintainers, Maintainers may push (umbrella)" \
  [ "$(forge_q 'calls.select { |c| c["endpoint"].include?("protected_branches") }.map { |c| [c["method"], c["body"] && c["body"].values_at("name", "push_access_level", "merge_access_level", "allow_force_push").join(" ")].compact.join(" ") }.join(",")')" = "DELETE,POST release/3 40 40 false" ]
check "the umbrella does not require a pipeline to merge (it has none)" \
  [ "$(forge_q 'calls.count { |c| c["body"] && c["body"]["only_allow_merge_if_pipeline_succeeds"] }')" = 0 ]
check "tags are protected for Maintainers" \
  [ "$(forge_q 'calls.select { |c| c["endpoint"].end_with?("protected_tags") }.map { |c| [c["body"]["name"], c["body"]["create_access_level"]].join(" ") }.join(",")')" = "*.*.* 40" ]

# where the forge and owner come from, and failures
reset_calls
rc=0; out=$(tw new ws-bad --forge bitbucket --owner x 2>&1) || rc=$?
check "an unknown forge is a usage error, nothing written (rc $rc)" bash -c '[ "$0" -eq 2 ] && [ ! -e "$1/ws-bad" ] && grep -q bitbucket <<< "$2"' "$rc" "$WORK" "$out"
rc=0; out=$(tw new ws-bad --forge github 2>&1) || rc=$?
check "--forge without --owner is a usage error, nothing written (rc $rc)" bash -c '[ "$0" -eq 2 ] && [ ! -e "$1/ws-bad" ] && grep -q -- --owner <<< "$2"' "$rc" "$WORK" "$out"
rc=0; out=$(TW_OPTS=("${FORGE_OPTS[@]}" -e FAKE_GH_AUTH=none); tw new ws-bad --forge github --owner test-dev 2>&1) || rc=$?
check "gh not logged in: new fails before writing anything, saying so (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/ws-bad" ] && grep -q "gh auth login" <<< "$2"' "$rc" "$WORK" "$out"
rc=0; out=$(tw new ws-bad --forge github --owner missing-org 2>&1) || rc=$?
check "a GitHub owner that is neither the login nor an organisation: new fails before writing anything (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/ws-bad" ] && grep -q "missing-org" <<< "$2"' "$rc" "$WORK" "$out"
for s in "free test-dev" "free acme-org" "hidden test-dev"; do
  read -r plan owner <<< "$s"
  rc=0; out=$(TW_OPTS=("${FORGE_OPTS[@]}" -e FAKE_GH_PLAN="$plan"); tw new ws-bad --forge github --owner "$owner" 2>&1) || rc=$?
  check "a private repo under $owner on GitHub's free plan (plan $plan): refused before writing or creating anything, naming --public (rc $rc)" \
    bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/ws-bad" ] && grep -q "free plan" <<< "$2" && grep -q -- "--public" <<< "$2"' "$rc" "$WORK" "$out"
done
check "none of them created a repo" [ "$(forge_q 'calls.count { |c| c["method"] != "GET" }')" = 0 ]
rc=0; out=$(TW_OPTS=("${FORGE_OPTS[@]}" -e FAKE_GH_PLAN=free); tw new ws-free --public --forge github --owner test-dev 2>&1) || rc=$?
check "a public one is created on the free plan (rc $rc)" [ "$rc" -eq 0 ]
rc=0; out=$(tw new ws-bad --forge gitlab --owner missing/group 2>&1) || rc=$?
check "a GitLab group that does not exist: new fails before writing anything (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/ws-bad" ] && grep -q "missing/group" <<< "$2"' "$rc" "$WORK" "$out"
rc=0; out=$(tw new ws-bad --owner some-group 2>&1) || rc=$?
check "a plain --owner without --forge is a usage error (rc $rc)" bash -c '[ "$0" -eq 2 ] && [ ! -e "$1/ws-bad" ]' "$rc" "$WORK"
check "a plain --owner on gitlab goes to gitlab.com" [ "$(forge_q 'calls.select { |c| c["cli"] == "glab" }.map { |c| c["host"] }.uniq.join(",")')" = gitlab.com ]
mkdir -p "$WORK/again"
rc=0; out=$(tw_in "$WORK/again" new ws-gh --forge github --owner test-dev 2>&1) || rc=$?
check "a repo name taken on the forge: fails naming it, the local Workspace is kept (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "already exists" <<< "$1" && [ -f "$2/again/ws-gh/.thecore-workspace-stamp.json" ]' "$rc" "$out" "$WORK"
rc=0; help_new=$(tw help new 2>&1) || rc=$?
check "help new lists --forge, --owner and --public" bash -c 'for o in --forge --owner --public; do grep -q -- "$o" <<< "$0" || exit 1; done' "$help_new"
TW_OPTS=()

# the forge resolution's other sources (WORKSPACE.md, the umbrella's origin):
# the tool's own unit tests, in the image's Ruby
rc=0; out=$("${DOCKER[@]}" run --rm -i --user "$(id -u):$(id -g)" -v "$REPO:/repo:ro" -w /repo/workspace-tool -e HOME=/tmp "$DEV" \
  bash -c 'for t in test/*_test.rb; do ruby -Ilib "$t" || exit 1; done' < /dev/null 2>&1) || rc=$?
check "workspace-tool's unit tests pass (rc $rc: $(grep -E 'Failure|Error|runs,' <<< "$out" | head -5 | tr '\n' ' '))" [ "$rc" -eq 0 ]

# ── add-app, add-atom, add-companion (existing repos) ─────────────────────────
echo "=== add-app, add-atom, add-companion ==="
# Local bare repos stand in for the forge: host apps and ATOMs on release/3, a
# companion on its default branch main. Fixtures are built with the host's git.
REMOTES=$WORK/remotes; mkdir -p "$REMOTES"
HG=(git -c user.name=Fixture -c user.email=fixture@example.test -c protocol.file.allow=always)
# fixture <name> <branch> <function writing its files>: $REMOTES/<name>.git
fixture() {
  local src=$WORK/src/$1
  mkdir -p "$src" && "${HG[@]}" init -q -b "$2" "$src" && (cd "$src" && "$3")
  "${HG[@]}" -C "$src" add -A && "${HG[@]}" -C "$src" commit -q -m initial
  "${HG[@]}" clone -q --bare "$src" "$REMOTES/$1.git"
}
# upstream <name> <branch>: someone else pushes one commit to the remote's <branch>
upstream() {
  local up=$WORK/up/$1-$RANDOM
  "${HG[@]}" clone -q -b "$2" "$REMOTES/$1.git" "$up" && echo "$RANDOM" > "$up/upstream.txt"
  "${HG[@]}" -C "$up" add -A && "${HG[@]}" -C "$up" commit -q -m upstream && "${HG[@]}" -C "$up" push -q origin "$2"
}
remote_tip() { git --git-dir="$REMOTES/$1.git" rev-parse "$2"; }
shop_app_files() { mkdir config && touch config/application.rb && printf 'source "https://rubygems.org"\n\ngem "rails", "~> 8.1.4"\n' > Gemfile; }
crm_files() {
  mkdir config && touch config/application.rb && printf '%s\n' 'source "https://rubygems.org"' '' 'gem "rails", "~> 8.1.4"' '' \
    'source "https://gems.example.test" do' '  gem "other_atom", "~> 2.0"' 'end' > Gemfile
}
atom_files() { # atom_files <gem> <Module> <version> [allowed_push_host]
  mkdir -p "lib/$1" && printf 'module %s\n  VERSION = "%s"\nend\n' "$2" "$3" > "lib/$1/version.rb"
  printf 'source "https://rubygems.org"\ngemspec\n' > Gemfile
  { echo "require_relative \"lib/$1/version\""; echo "Gem::Specification.new do |spec|"
    echo "  spec.name = \"$1\""; echo "  spec.version = $2::VERSION"; echo '  spec.summary = "A fixture ATOM"'
    echo '  spec.authors = ["Fixture"]'; echo '  spec.files = []'
    [ -n "${4:-}" ] && echo "  spec.metadata[\"allowed_push_host\"] = \"$4\""; echo "end"; } > "$1.gemspec"
}
atom_one_files() { atom_files atom_one AtomOne 3.4.2 https://gems.example.test; }
atom_pub_files() { atom_files atom_pub AtomPub 1.2.0; }
companion_files() { echo "a companion" > README.md; }
fixture shop-app release/3 shop_app_files; fixture crm release/3 crm_files
fixture atom-one release/3 atom_one_files; fixture atom-pub release/3 atom_pub_files
fixture tool main companion_files

tw new ws-sub > /dev/null
WS2=$WORK/ws-sub; G2=(git -C "$WS2")
# the umbrella's own remote, for sync's push
"${HG[@]}" clone -q --bare "$WS2" "$REMOTES/ws-sub.git"
"${G2[@]}" remote add origin "$REMOTES/ws-sub.git" && "${G2[@]}" fetch -q origin && "${G2[@]}" branch -q -u origin/release/3
# submodules from local bare repos need git's file protocol; the PG of the db section
TW_OPTS=(--network "$NET" -e PGHOST=db -e PGUSER=postgres
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=protocol.file.allow -e GIT_CONFIG_VALUE_0=always)
commits() { "${G2[@]}" rev-list --count HEAD; }

rc=0; out=$(tw_in "$WS2" add-app 2>&1) || rc=$?
check "add-app with no URL is a usage error, exit 2 (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -qi usage <<< "$1"' "$rc" "$out"
rc=0; out=$(tw add-app "$REMOTES/shop-app.git" 2>&1) || rc=$?
check "add-app outside a Workspace fails saying so (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q Workspace <<< "$1"' "$rc" "$out"
before=$(commits)
rc=0; out=$(tw_in "$WS2" add-app "$REMOTES/tool.git" 2>&1) || rc=$?
check "add-app of a repo with no release/3 fails naming the branch, leaving nothing (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q release/3 <<< "$1" && [ ! -e "$2/apps/tool" ] && [ ! -e "$2/.gitmodules" ] && [ -z "$(git -C "$2" status --porcelain)" ]' \
  "$rc" "$out" "$WS2"

rc=0; out=$(tw_in "$WS2" add-app "$REMOTES/shop-app.git" 2>&1) || rc=$?
check "add-app <url> succeeds (rc $rc: $out)" [ "$rc" -eq 0 ]
check "the app is a submodule in apps/ tracking release/3" bash -c '
  [ "$(git -C "$0" config -f .gitmodules submodule.apps/shop-app.url)" = "$1" ] &&
  [ "$(git -C "$0" config -f .gitmodules submodule.apps/shop-app.branch)" = release/3 ]' "$WS2" "$REMOTES/shop-app.git"
check "it is initialised and checked out on release/3" [ "$(git -C "$WS2/apps/shop-app" symbolic-ref --short HEAD 2> /dev/null)" = release/3 ]
check "one umbrella commit adds it, the developer's" bash -c '
  [ "$(git -C "$0" rev-list --count HEAD)" = $(($1 + 1)) ] && [ "$(git -C "$0" log -1 --format="%s|%an")" = "chore(workspace): add app shop-app|Test Dev" ]' "$WS2" "$before"
check "the umbrella's tree is clean" [ -z "$("${G2[@]}" status --porcelain)" ]
check "the app has its local Bundler config (path vendor/bundle)" grep -q 'BUNDLE_PATH: "vendor/bundle"' "$WS2/apps/shop-app/.bundle/config"
# (BUNDLE_APP_CONFIG=.bundle as in the Workspace's devcontainer: test/workspace.sh)
check "Bundler reads it" bash -c '"$@" | grep -q "vendor/bundle"' _ "${DOCKER[@]}" run --rm -i --user "$(id -u):$(id -g)" -v "$WORK:$WORK" \
  -w "$WS2/apps/shop-app" -e HOME=/tmp -e BUNDLE_APP_CONFIG=.bundle "$DEV" bash -c 'bundle config get path' < /dev/null
check "the local Bundler files leave the app's tree clean" [ -z "$(git -C "$WS2/apps/shop-app" status --porcelain)" ]
check "its _dev and _test databases exist" bash -c '[[ " $0 " == *" shop_app_dev "* ]] && [[ " $0 " == *" shop_app_test "* ]]' "$(dbs)"
rc=0; out=$(tw_in "$WS2/apps" add-app "$REMOTES/crm.git" 2>&1) || rc=$?
check "add-app works from a folder inside the Workspace (rc $rc: $out)" bash -c '[ "$0" -eq 0 ] && [ -d "$1/apps/crm/config" ]' "$rc" "$WS2"
rc=0; out=$(tw_in "$WS2" add-app "$REMOTES/shop-app.git" 2>&1) || rc=$?
check "adding an app already there fails naming it (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q apps/shop-app <<< "$1"' "$rc" "$out"

before=$(commits)
rc=0; out=$(tw_in "$WS2" add-atom "$REMOTES/atom-one.git" --app no-such-app 2>&1) || rc=$?
check "add-atom --app naming a missing app fails first, leaving nothing (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q no-such-app <<< "$1" && [ ! -e "$2/atoms/atom-one" ]' "$rc" "$out" "$WS2"
rc=0; out=$(tw_in "$WS2" add-atom "$REMOTES/atom-one.git" --app shop-app --app crm 2>&1) || rc=$?
check "add-atom <url> --app shop-app --app crm succeeds (rc $rc: $out)" [ "$rc" -eq 0 ]
check "the ATOM is a submodule in atoms/ on release/3" bash -c '
  [ "$(git -C "$0" config -f .gitmodules submodule.atoms/atom-one.branch)" = release/3 ] &&
  [ "$(git -C "$0/atoms/atom-one" symbolic-ref --short HEAD)" = release/3 ]' "$WS2"
check "one umbrella commit adds it" bash -c '
  [ "$(git -C "$0" rev-list --count HEAD)" = $(($1 + 1)) ] && [ "$(git -C "$0" log -1 --format=%s)" = "chore(workspace): add ATOM atom-one" ]' "$WS2" "$before"
check "the ATOM has its local Bundler config and databases" bash -c '
  grep -q "BUNDLE_PATH: \"vendor/bundle\"" "$0/atoms/atom-one/.bundle/config" && [[ " $1 " == *" atom_one_dev "* ]]' "$WS2" "$(dbs)"
# The Gemfiles as Bundler reads them: name|requirement|source block (- for none).
gems() {
  "${DOCKER[@]}" run --rm -i -v "$WORK:$WORK" "$DEV" ruby -e '
    r = []; src = nil; o = Object.new
    o.define_singleton_method(:source) { |u, &b| next unless b; src = u; b.call; src = nil }
    o.define_singleton_method(:gem) { |n, *req, **_| r << [n, req.join(","), src || "-"].join("|") }
    %i[ruby gemspec group git_source].each { |m| o.define_singleton_method(m) { |*_a, **_k, &b| b&.call } }
    o.instance_eval(File.read(ARGV[0]), ARGV[0]); puts r' "$1" < /dev/null 2>&1 | tr '\n' ' '
}
blocks() { grep -c '^source "https://gems.example.test" do$' "$1"; }
check "a private ATOM goes into the app's private source block, created when missing: $(gems "$WS2/apps/shop-app/Gemfile")" \
  bash -c '[ "$0" = "rails|~> 8.1.4|- atom_one|~> 3.4|https://gems.example.test " ] && [ "$(grep -c "^source \"https://gems.example.test\" do$" "$1")" = 1 ]' \
  "$(gems "$WS2/apps/shop-app/Gemfile")" "$WS2/apps/shop-app/Gemfile"
check "or into the existing one, still a single block: $(gems "$WS2/apps/crm/Gemfile")" \
  bash -c '[ "$0" = "rails|~> 8.1.4|- other_atom|~> 2.0|https://gems.example.test atom_one|~> 3.4|https://gems.example.test " ] && [ "$1" = 1 ]' \
  "$(gems "$WS2/apps/crm/Gemfile")" "$(blocks "$WS2/apps/crm/Gemfile")"
check "the apps' Gemfile changes are left to the developer, with what to do next" bash -c '
  git -C "$0/apps/crm" diff --quiet -- Gemfile; [ $? -eq 1 ] && grep -q "bundle install" <<< "$1"' "$WS2" "$out"
cp "$WS2/apps/crm/Gemfile" "$WORK/crm-Gemfile"
rc=0; out=$(tw_in "$WS2" add-atom "$REMOTES/atom-one.git" --app crm 2>&1) || rc=$?
check "add-atom of an ATOM already in the Workspace, with --app, only adds it to apps lacking it (rc $rc: $out)" \
  bash -c '[ "$0" -eq 0 ] && cmp -s "$1" "$2" && grep -q "already" <<< "$3"' "$rc" "$WORK/crm-Gemfile" "$WS2/apps/crm/Gemfile" "$out"
rc=0; out=$(tw_in "$WS2" add-atom "$REMOTES/atom-pub.git" --app shop-app 2>&1) || rc=$?
check "a public ATOM (no private push host) is a top-level ~> X.Y line (rc $rc): $(gems "$WS2/apps/shop-app/Gemfile")" \
  bash -c '[ "$0" -eq 0 ] && [ "$1" = "rails|~> 8.1.4|- atom_one|~> 3.4|https://gems.example.test atom_pub|~> 1.2|- " ]' \
  "$rc" "$(gems "$WS2/apps/shop-app/Gemfile")"
git -C "$WS2/apps/shop-app" checkout -q -- Gemfile; git -C "$WS2/apps/crm" checkout -q -- Gemfile

before=$(commits)
rc=0; out=$(tw_in "$WS2" add-companion "$REMOTES/tool.git" 2>&1) || rc=$?
check "add-companion <url> succeeds (rc $rc: $out)" [ "$rc" -eq 0 ]
check "the companion is a submodule in companions/ on its default branch" bash -c '
  [ "$(git -C "$0" config -f .gitmodules submodule.companions/tool.url)" = "$1" ] &&
  [ "$(git -C "$0/companions/tool" symbolic-ref --short HEAD)" = main ]' "$WS2" "$REMOTES/tool.git"
check "one umbrella commit adds it" bash -c '
  [ "$(git -C "$0" rev-list --count HEAD)" = $(($1 + 1)) ] && [ "$(git -C "$0" log -1 --format=%s)" = "chore(workspace): add companion tool" ]' "$WS2" "$before"
check "a companion gets no Bundler config and no database" bash -c '[ ! -e "$0/companions/tool/.bundle" ] && [[ " $1 " != *" tool_"* ]]' "$WS2" "$(dbs)"

# ── status ────────────────────────────────────────────────────────────────────
echo "=== status ==="
upstream shop-app release/3; upstream atom-pub release/3                   # behind
echo changed >> "$WS2/atoms/atom-one/Gemfile"                              # dirty
"${HG[@]}" -C "$WS2/apps/crm" commit -q --allow-empty -m "local work"      # unpushed
git -C "$WS2/companions/tool" checkout -q -b experiment                    # off-branch
rc=0; out=$(tw_in "$WS2" status 2>&1) || rc=$?
check "status exits 0 (rc $rc)" [ "$rc" -eq 0 ]
line() { grep -E "^ *$1( |$)" <<< "$out"; }
for s in apps/shop-app apps/crm atoms/atom-one atoms/atom-pub companions/tool; do
  check "status lists $s" bash -c 'grep -qE "^ *$0( |$)" <<< "$1"' "$s" "$out"
done
check "a submodule behind its tracked branch: $(line apps/shop-app)" grep -q "behind 1" <<< "$(line apps/shop-app)"
check "a dirty one: $(line atoms/atom-one)" grep -q "dirty" <<< "$(line atoms/atom-one)"
check "one off its tracked branch: $(line companions/tool)" grep -q "off-branch" <<< "$(line companions/tool)"
check "one with unpushed commits: $(line apps/crm)" grep -q "unpushed 1" <<< "$(line apps/crm)"

mv "$REMOTES/crm.git" "$REMOTES/crm.gone"
out=$(tw_in "$WS2" status 2>&1)
check "one that cannot be fetched says so, with what is known: $(line apps/crm)" bash -c 'grep -q "fetch failed.*unpushed 1" <<< "$0"' "$(line apps/crm)"
check "--offline fetches nothing, so nothing failed" bash -c '! grep -q "fetch failed" <<< "$0"' "$(tw_in "$WS2" status --offline 2>&1)"
mv "$REMOTES/crm.gone" "$REMOTES/crm.git"

# ── sync ──────────────────────────────────────────────────────────────────────
echo "=== sync ==="
before=$(commits); crm_ptr=$("${G2[@]}" rev-parse HEAD:apps/crm); one_ptr=$("${G2[@]}" rev-parse HEAD:atoms/atom-one)
tool_ptr=$("${G2[@]}" rev-parse HEAD:companions/tool)
rc=0; out=$(tw_in "$WS2" sync 2>&1) || rc=$?
check "sync exits 0 even with skipped submodules (rc $rc: $out)" [ "$rc" -eq 0 ]
check "the behind submodules are fast-forwarded to their tracked tip" bash -c '
  [ "$(git -C "$0/apps/shop-app" rev-parse HEAD)" = "$1" ] && [ "$(git -C "$0/atoms/atom-pub" rev-parse HEAD)" = "$2" ]' \
  "$WS2" "$(remote_tip shop-app release/3)" "$(remote_tip atom-pub release/3)"
check "one umbrella commit records their pointers" bash -c '
  [ "$(git -C "$0" rev-list --count HEAD)" = $(($1 + 1)) ] && [ "$(git -C "$0" log -1 --format=%s)" = "chore(workspace): sync submodule pointers" ] &&
  [ "$(git -C "$0" rev-parse HEAD:apps/shop-app)" = "$2" ] && [ "$(git -C "$0" rev-parse HEAD:atoms/atom-pub)" = "$3" ]' \
  "$WS2" "$before" "$(remote_tip shop-app release/3)" "$(remote_tip atom-pub release/3)"
check "and pushes it" [ "$(remote_tip ws-sub release/3)" = "$("${G2[@]}" rev-parse HEAD)" ]
for s in "atoms/atom-one:local changes:$one_ptr" "apps/crm:unpushed:$crm_ptr" "companions/tool:experiment:$tool_ptr"; do
  IFS=: read -r p why ptr <<< "$s"
  check "it skips $p, naming it and why ($why), its pointer kept" \
    bash -c 'grep -i "$1" <<< "$0" | grep -qi "$2" && [ "$(git -C "$3" rev-parse HEAD:"$1")" = "$4" ]' "$out" "$p" "$why" "$WS2" "$ptr"
done
check "it leaves the skipped work alone" bash -c '
  grep -q changed "$0/atoms/atom-one/Gemfile" && [ "$(git -C "$0/apps/crm" log -1 --format=%s)" = "local work" ] &&
  [ "$(git -C "$0/companions/tool" symbolic-ref --short HEAD)" = experiment ]' "$WS2"
before=$(commits)
rc=0; tw_in "$WS2" sync > /dev/null 2>&1 || rc=$?
check "with nothing to move, sync makes no commit (rc $rc)" bash -c '[ "$0" -eq 0 ] && [ "$(git -C "$1" rev-list --count HEAD)" = "$2" ]' "$rc" "$WS2" "$before"
git -C "$WS2/companions/tool" checkout -q main; upstream tool main
rc=0; tw_in "$WS2" sync > /dev/null 2>&1 || rc=$?
check "a companion follows its default branch (rc $rc)" bash -c '
  [ "$0" -eq 0 ] && [ "$(git -C "$1" rev-parse HEAD:companions/tool)" = "$2" ]' "$rc" "$WS2" "$(remote_tip tool main)"
# A fresh clone of the umbrella: submodules initialised by git on a detached HEAD.
"${HG[@]}" clone -q --recurse-submodules "$REMOTES/ws-sub.git" "$WORK/ws-clone" 2> /dev/null
upstream shop-app release/3
rc=0; out=$(tw_in "$WORK/ws-clone" sync 2>&1) || rc=$?
check "in a fresh clone (detached submodules) sync moves them onto their tracked branch (rc $rc: $out)" bash -c '
  [ "$0" -eq 0 ] && [ "$(git -C "$1/apps/shop-app" symbolic-ref --short HEAD)" = release/3 ] &&
  [ "$(git -C "$1" rev-parse HEAD:apps/shop-app)" = "$2" ]' "$rc" "$WORK/ws-clone" "$(remote_tip shop-app release/3)"
check "and gives the apps and ATOMs git checked out add-app's Bundler path, their trees clean, saying so" bash -c '
  for r in apps/shop-app atoms/atom-one; do grep -q "BUNDLE_PATH: \"vendor/bundle\"" "$0/$r/.bundle/config" && [ -z "$(git -C "$0/$r" status --porcelain)" ] || exit 1; done
  [ ! -e "$0/companions/tool/.bundle" ] && grep -q "bundle install" <<< "$1"' "$WORK/ws-clone" "$out"
rc=0; out=$(tw_in "$WORK/ws-clone" sync 2>&1) || rc=$?
check "only once (rc $rc)" bash -c '[ "$0" -eq 0 ] && ! grep -q "bundle install" <<< "$1"' "$rc" "$out"
# add-atom --new --with: refused before a forge is asked for or anything written
# (this Workspace has two apps, without a Gemfile.lock)
with_refused() { # with_refused <what> <exit code> <text> <add-atom options>...
  local what=$1 want=$2 text=$3 rc=0 out; shift 3
  out=$(tw_in "$WS2" add-atom "$@" 2>&1) || rc=$?
  check "$what (rc $rc: $out)" bash -c '[ "$0" = "$1" ] && grep -qF -- "$2" <<< "$3" && [ ! -e "$4/atoms/orders" ]' "$rc" "$want" "$text" "$out" "$WS2"
}
with_refused "--with without --new is a usage error" 2 "--with only with --new" "$REMOTES/atom-one.git" --with atom_one
with_refused "with several apps --with asks which one gives the versions, naming them" 2 "--versions-from (crm, shop-app)" --new orders --public --with atom_one
with_refused "--versions-from a missing app is refused" 1 "no app apps/nope" --new orders --public --with atom_one --versions-from nope
with_refused "an app with no Gemfile.lock is refused" 1 "apps/crm has no Gemfile.lock" --new orders --public --with atom_one --versions-from crm
printf 'GEM\n  remote: https://rubygems.org/\n  specs:\n    atom_one (3.4.2)\n      other (~> 1.0)\n' > "$WS2/apps/crm/Gemfile.lock"
with_refused "an ATOM the app does not resolve is refused, naming it only" 1 "does not have other, no_such:" --new orders --public --with atom_one,other --with no_such --versions-from crm
with_refused "a malformed name is a usage error" 2 "'bad name'" --new orders --public --with "atom_one,bad name" --versions-from crm
with_refused "--versions-from without --with is a usage error" 2 "only for --with" --new orders --public --versions-from crm
rm "$WS2/apps/crm/Gemfile.lock"
# The umbrella itself: behind, with commits of its own, both.
GC=("${HG[@]}" -C "$WORK/ws-clone")
rc=0; out=$(tw_in "$WS2" sync 2>&1) || rc=$?
check "an umbrella behind its remote is fast-forwarded first: no second commit, nothing refused (rc $rc: $out)" bash -c '
  [ "$0" -eq 0 ] && [ "$(git -C "$1" rev-parse HEAD)" = "$2" ] && [ "$(git -C "$1/apps/shop-app" rev-parse HEAD)" = "$3" ]' \
  "$rc" "$WS2" "$(remote_tip ws-sub release/3)" "$(remote_tip shop-app release/3)"
"${GC[@]}" commit -q --allow-empty -m "docs: a note"
rc=0; out=$(tw_in "$WORK/ws-clone" sync 2>&1) || rc=$?
check "an unpushed umbrella commit is pushed even when no pointer moved (rc $rc: $out)" bash -c '
  [ "$0" -eq 0 ] && [ "$1" = "$2" ] && grep -q "Pushed release/3" <<< "$3"' "$rc" "$(remote_tip ws-sub release/3)" "$("${GC[@]}" rev-parse HEAD)" "$out"
"${HG[@]}" -C "$WS2" commit -q --allow-empty -m "docs: another note"; upstream atom-pub release/3
before=$("${G2[@]}" rev-parse HEAD:atoms/atom-pub HEAD) at=$(git -C "$WS2/atoms/atom-pub" rev-parse HEAD) tip=$(remote_tip ws-sub release/3)
rc=0; out=$(tw_in "$WS2" sync 2>&1) || rc=$?
check "an umbrella that diverged from its remote: sync stops before any change, saying what to do (rc $rc: $out)" bash -c '
  [ "$0" -eq 1 ] && grep -q diverged <<< "$1" && grep -q "git pull --rebase" <<< "$1" && [ "$2" = "$3" ] && [ "$4" = "$5" ] && [ "$6" = "$7" ]' "$rc" "$out" \
  "$before" "$("${G2[@]}" rev-parse HEAD:atoms/atom-pub HEAD)" "$at" "$(git -C "$WS2/atoms/atom-pub" rev-parse HEAD)" "$tip" "$(remote_tip ws-sub release/3)"
"${HG[@]}" -C "$WS2" pull -q --rebase --no-recurse-submodules
rc=0; out=$(tw_in "$WS2" sync 2>&1) || rc=$?
check "after that it goes through (rc $rc: $out)" bash -c '[ "$0" -eq 0 ] && [ "$1" = "$2" ]' "$rc" "$("${G2[@]}" rev-parse HEAD)" "$(remote_tip ws-sub release/3)"
TW_OPTS=()

# ── link, unlink, test, linked status (#89) ───────────────────────────────────
echo "=== link, unlink, test ==="
# Two ATOMs, atom_b depending on atom_a, published as 1.0.0 on a private-style
# gem server (a file:// index) and checked out in atoms/ as 1.0.1. Three apps:
# shop names only atom_b (atom_a comes with it), crm both (atom_b in a file its
# Gemfile evaluates), blog neither, and its suite fails.
# One long-running container of the dev image stands in for the Workspace's
# devcontainer: installed gems last from one command to the next.
# shellcheck source=test/fixtures/rails-app.sh
. test/fixtures/rails-app.sh
LK=tw-tool-link-$$; CONTAINERS+=("$LK")
"${DOCKER[@]}" run -d --name "$LK" --network "$NET" --user "$(id -u):$(id -g)" -v "$WORK:$WORK" -e HOME=/tmp/home \
  -e BUNDLE_APP_CONFIG=.bundle -e PGHOST=db -e PGUSER=postgres "${GIT_ID[@]}" -e DB_LOG="$WORK/db.log" -e ATOM_LOG="$WORK/atoms.log" \
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=protocol.file.allow -e GIT_CONFIG_VALUE_0=always "$DEV" sleep infinity > /dev/null
in_dev() { local dir=$1; shift; "${DOCKER[@]}" exec -i -w "$dir" "$LK" bash -c "$1" < /dev/null; }  # in_dev <dir> '<command>'
in_dev / 'mkdir -p $HOME'

check "the dev image's Bundler is 4, whose bin/rails reads the local gemfile setting (else build it on a current thecore-common)" \
  bash -c '[[ "$0" =~ (^| )4\. ]]' "$(in_dev / 'bundle --version')"
GEMS=$WORK/gemserver; mkdir -p "$GEMS/gems"
link_atom() { # link_atom <gem> <Module> <dependency or ''>: files in the current folder
  mkdir -p "lib" test
  printf 'module %s\n  ORIGIN = "local"\nend\n' "$2" > "lib/$1.rb"
  [ -z "$3" ] || printf 'require "%s"\n%s' "$3" "$(cat "lib/$1.rb")" > "lib/$1.rb"
  echo 1.0.1 > VERSION
  { echo "Gem::Specification.new do |s|"; echo "  s.name = \"$1\"; s.version = File.read(File.join(__dir__, \"VERSION\")).strip"
    echo '  s.summary = "A fixture ATOM"; s.authors = ["Fixture"]; s.files = Dir.chdir(__dir__) { Dir["lib/**/*", "VERSION"] }'
    [ -z "$3" ] || echo "  s.add_dependency \"$3\", \"~> 1.0\""; echo end; } > "$1.gemspec"
  printf 'require "rake/testtask"\nRake::TestTask.new { |t| t.libs << "test"; t.pattern = "test/*_test.rb" }\n' > Rakefile
  printf 'Gemfile.lock\nlog/\ntmp/\n' > .gitignore
}
atom_a_files() {
  link_atom atom_a AtomA ''
  printf 'source "https://rubygems.org"\ngemspec\ngem "rake"\ngem "minitest", "~> 5.20"\n' > Gemfile
  printf 'require "minitest/autorun"\nrequire "atom_a"\nclass ATest < Minitest::Test\n  def test_origin = assert_equal("local", AtomA::ORIGIN)\nend\n' > test/a_test.rb
}
atom_b_files() {
  link_atom atom_b AtomB atom_a
  printf 'source "https://rubygems.org"\ngemspec\ngem "rails", "~> 8.1.4"\ngem "pg"\ngem "minitest", "~> 5.20"\nsource "file://%s" do\n  gem "atom_a"\nend\n' "$GEMS" > Gemfile
  rails_app test/dummy ../../../Gemfile
  echo "run Rails.application" > test/dummy/config.ru # Rails.root, whatever the current folder
  mv test/dummy/test/db_test.rb test/db_test.rb; rm -r test/dummy/test
  printf 'ENV["RAILS_ENV"] ||= "test"\nrequire_relative "dummy/config/environment"\nrequire "rails/test_help"\n' > test/test_helper.rb
}
host_app() { # host_app: a host app in the current folder, its test logging where its ATOMs come from
  rails_app . ../Gemfile
  printf 'log/\ntmp/\n' > .gitignore
  cat > test/atoms_test.rb <<'RUBY'
require_relative "test_helper"
class AtomsTest < ActiveSupport::TestCase
  test "logs the ATOMs it runs on" do
    app = Rails.root.basename.to_s
    origins = %w[AtomA AtomB].map { |atom| Object.const_defined?(atom) ? Object.const_get(atom)::ORIGIN : "none" }
    File.open(ENV.fetch("ATOM_LOG"), "a") { |f| f.puts "#{app} #{origins.join(' ')}" }
    refute_equal ENV.fetch("BREAK", "blog"), app, "this suite fails on purpose"
  end
end
RUBY
}
GEMFILE_HEAD='source "https://rubygems.org"\ngem "rails", "~> 8.1.4"\ngem "pg"\ngem "minitest", "~> 5.20"\n'
shop_files() { host_app; printf "$GEMFILE_HEAD"'source "file://%s" do\n  gem "atom_b", "~> 1.0"\nend\n' "$GEMS" > Gemfile; }
crm2_files() {
  host_app; printf "$GEMFILE_HEAD"'group :development, :test do\n  gem "atom_a",\n      "~> 1.0", source: "file://%s"\nend\neval_gemfile "Gemfile.atoms"\n' "$GEMS" > Gemfile
  printf 'source "file://%s" do\n  gem "atom_b",\n      "~> 1.0", require: "atom_b"\nend\n' "$GEMS" > Gemfile.atoms
}
blog_files() { host_app; printf "$GEMFILE_HEAD" > Gemfile; }
fixture atom-a release/3 atom_a_files; fixture atom-b release/3 atom_b_files   # folder and gem names differ
in_dev "$WORK" "for a in a b; do rm -rf /tmp/pub; cp -r src/atom-\$a /tmp/pub; cd /tmp/pub; echo 1.0.0 > VERSION
  sed -i 's/\"local\"/\"published\"/' lib/*.rb; gem build -q -o $GEMS/gems/atom_\$a-1.0.0.gem atom_\$a.gemspec > /dev/null; cd $WORK; done
  gem generate_index -q -d $GEMS > /dev/null" > "$WORK/gems.log" 2>&1 || true
# link_app <app> <files function>: an app fixture with its Gemfile.lock committed
link_app() {
  mkdir -p "$WORK/src/$1" && (cd "$WORK/src/$1" && "$2")
  in_dev "$WORK/src/$1" 'bundle install --prefer-local --quiet' >> "$WORK/gems.log" 2>&1 || fail "$1's fixture bundle: $(tail -5 "$WORK/gems.log")"
  fixture "$1" release/3 true
}
link_app shop shop_files; link_app blog blog_files
# crm2's lock was written by an older Bundler, as many apps' are: Bundler restarts
# as that version, whose bin/rails ignores the local gemfile setting
link_app crm2 crm2_files
sed -i '/^BUNDLED WITH/{n;s/[0-9.]*$/2.6.9/}' "$WORK/src/crm2/Gemfile.lock"
"${HG[@]}" -C "$WORK/src/crm2" commit -qam "older Bundler" && "${HG[@]}" -C "$WORK/src/crm2" push -q "$REMOTES/crm2.git" release/3

tw new ws-link > /dev/null
WS3=$WORK/ws-link
for a in shop crm2 blog; do "${HG[@]}" -C "$WS3" submodule add -q -b release/3 "$REMOTES/$a.git" "apps/$a"; done
for a in atom-a atom-b; do "${HG[@]}" -C "$WS3" submodule add -q -b release/3 "$REMOTES/$a.git" "atoms/$a"; done
"${HG[@]}" -C "$WS3" commit -qm "apps and ATOMs"
tool() { in_dev "$WS3" "$1 thecore-workspace ${*:2} 2>&1"; }           # tool '<env>' <args>
real_sums() { (cd "$WS3/apps" && sha256sum shop/Gemfile* crm2/Gemfile* blog/Gemfile* | grep -v Gemfile.workspace); }
versions() { in_dev "$WS3/apps/$1" 'bundle list 2> /dev/null' | sed -nE 's/^ *\* (atom_[ab]) \(([0-9.]+).*/\1 \2/p' | tr '\n' ' '; }
clean() { [ -z "$(git -C "$WS3" status --porcelain --ignore-submodules=none)" ]; }
unlinked_files() { [ ! -e "$WS3/apps/$1/Gemfile.workspace" ] && [ ! -e "$WS3/apps/$1/Gemfile.workspace.lock" ] && ! grep -qsE "GEMFILE|VERSION" "$WS3/apps/$1/.bundle/config"; }
SUMS=$(real_sums)
check "the fixture apps start on the published ATOMs ($(versions shop))" [ "$(versions shop)" = "atom_a 1.0.0 atom_b 1.0.0 " ]
rc=0; out=$(tool '' status --offline) || rc=$?
check "with nothing linked status says so (rc $rc)" bash -c '[ "$0" -eq 0 ] && grep -q "No app is linked" <<< "$1" && ! grep -q "linked:" <<< "$1"' "$rc" "$out"

rc=0; out=$(tool '' link) || rc=$?
check "link with no ATOM is a usage error (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -qi usage <<< "$1"' "$rc" "$out"
rc=0; out=$(tool '' link no_such_atom) || rc=$?
check "an ATOM not in the Workspace is refused by name (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q no_such_atom <<< "$1"' "$rc" "$out"
rc=0; out=$(tool '' link atom_b --app no-such-app) || rc=$?
check "so is a missing app (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q no-such-app <<< "$1"' "$rc" "$out"

# direct, one app
rc=0; out=$(tool '' link atom_b --app shop) || rc=$?
check "link atom_b --app shop succeeds (rc $rc: $(tail -3 <<< "$out" | tr '\n' ' '))" [ "$rc" -eq 0 ]
check "shop resolves atom_b from atoms/, its dependency atom_a stays published ($(versions shop))" [ "$(versions shop)" = "atom_a 1.0.0 atom_b 1.0.1 " ]
check "crm2, not named, stays published" bash -c '[ "$0" = "atom_a 1.0.0 atom_b 1.0.0 " ]' "$(versions crm2)"
check "the real Gemfile and Gemfile.lock are unchanged" [ "$(real_sums)" = "$SUMS" ]
check "git sees nothing of the link, in the app or the umbrella" clean
for c in 'bundle list' 'bundle exec rails version' 'bin/rails runner 1' 'bin/rails test'; do
  err=$(in_dev "$WS3/apps/shop" "BREAK= $c 2>&1 > /dev/null") || true
  check "$c warns on stderr, naming the linked ATOM" bash -c 'grep -q "LINKED to local ATOMs: atom_b (" <<< "$0"' "$err"
done
check "it warns from a folder inside the app too, RUBYOPT=-W0 or not" \
  bash -c 'grep -q LINKED <<< "$0"' "$(in_dev "$WS3/apps/shop/config" 'RUBYOPT=-W0 bundle list 2>&1 > /dev/null')"
prompt() { "${DOCKER[@]}" run --rm -v "$WORK:$WORK:ro" -w "$1" "$DEV" bash -ic 'printf "%s" "${PS1@P}"' < /dev/null 2> /dev/null; }
check "the prompt shows linked in the linked app and its folders" \
  bash -c 'grep -q linked <<< "$0" && grep -q linked <<< "$1"' "$(prompt "$WS3/apps/shop")" "$(prompt "$WS3/apps/shop/config")"
check "and nowhere else" bash -c '[ -n "$0" ] && ! grep -q linked <<< "$0$1"' "$(prompt "$WS3/apps/crm2")" "$(prompt "$WS3")"
out=$(tool '' status --offline)
check "status lists shop's links ($(grep apps/shop <<< "$out"))" grep -qE '^apps/shop .*linked: atom_b$' <<< "$out"
check "and none for the others" bash -c '[ "$(grep -c "linked:" <<< "$0")" = 1 ]' "$out"

check "bin/rails in crm2 will run linked too, whatever Bundler wrote its lock" bash -c '
  grep -q LINKED <<< "$0"' "$(tool '' link atom_b --app crm2 > /dev/null; in_dev "$WS3/apps/crm2" 'bin/rails runner "\$stderr.puts AtomB::ORIGIN" 2>&1'; tool '' unlink atom_b --app crm2 > /dev/null)"

# transitive, every app that uses it, by folder name; adds to the existing links
rc=0; out=$(tool '' link atom-a) || rc=$?
check "link atom-a links every app that uses it, crm2 directly and shop only through atom_b (rc $rc: $(tail -3 <<< "$out" | tr '\n' ' '))" \
  bash -c '[ "$0" = 0 ] && [ "$1" = "atom_a 1.0.1 atom_b 1.0.1 " ] && [ "$2" = "atom_a 1.0.1 atom_b 1.0.0 " ]' "$rc" "$(versions shop)" "$(versions crm2)"
check "blog, which does not use it, is not linked" unlinked_files blog
rc=0; tool '' unlink atom_b > /dev/null || rc=$?
check "unlink atom_b keeps shop's other link ($(versions shop))" bash -c '[ "$0" = 0 ] && [ "$1" = "atom_a 1.0.1 atom_b 1.0.0 " ]' "$rc" "$(versions shop)"

# several together, and test <atom>
rc=0; out=$(tool '' link atom_a atom_b) || rc=$?
check "link atom_a atom_b links both in every app using them (rc $rc)" \
  bash -c '[ "$0" = 0 ] && [ "$1$2" = "atom_a 1.0.1 atom_b 1.0.1 atom_a 1.0.1 atom_b 1.0.1 " ]' "$rc" "$(versions shop)" "$(versions crm2)"
rm -f "$WORK/db.log" "$WORK/atoms.log"
rc=0; out=$(tool 'DATABASE_URL=postgres://nowhere/x' test atom_b) || rc=$?
summary=$(sed -n '/=== Summary/,$p' <<< "$out")
check "test atom_b passes (rc $rc: $(grep -m3 Error <<< "$out"; tail -5 <<< "$out" | tr '\n' ' '))" [ "$rc" -eq 0 ]
check "its summary has one line for the ATOM and each linked app, nothing else" \
  [ "$(sed 1d <<< "$summary" | tr -s ' ')" = "atoms/atom-b passed
apps/crm2 passed
apps/shop passed" ]
check "the apps' suites ran on the local ATOMs" [ "$(sort "$WORK/atoms.log")" = "crm2 local local
shop local local" ]
check "every suite ran on its _test database ($(sort -u "$WORK/db.log" | tr '\n' ' '))" [ "$(sort -u "$WORK/db.log")" = "atom_b_test
crm2_test
shop_test" ]
rc=0; out=$(tool 'BREAK=shop' test atom-b) || rc=$?
check "test atom-b with a failing linked app: exit 1, every suite still run, the summary naming it (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -qE "^apps/shop +FAILED \(bundle exec bin/rails test: exit 1\)" <<< "$1" && grep -qE "^apps/crm2 +passed" <<< "$1" && grep -q "failed: apps/shop$" <<< "$1"' "$rc" "$out"
rc=0; out=$(tool '' test) || rc=$?
check "test with neither an ATOM nor --all is a usage error (rc $rc)" [ "$rc" -eq 2 ]

# a checkout the app's requirement does not allow
echo 2.0.0 > "$WS3/atoms/atom-b/VERSION"
before=$(cat "$WS3/apps/shop/Gemfile.workspace" "$WS3/apps/shop/Gemfile.workspace.lock"); tool '' unlink atom_b --app crm2 > /dev/null || true
rc=0; out=$(tool '' link atom_b --app shop --app crm2) || rc=$?
check "a checkout outside the app's requirement: link fails naming the apps, with Bundler's message (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "bundle install failed in apps/shop" <<< "$1" && grep -q "bundle install failed in apps/crm2" <<< "$1" && grep -q "~> 1.0" <<< "$1"' "$rc" "$out"
check "and leaves them as they were" bash -c '[ "$0" = "$1" ] && ! grep -q "atom_b" "$2"' "$before" \
  "$(cat "$WS3/apps/shop/Gemfile.workspace" "$WS3/apps/shop/Gemfile.workspace.lock")" "$WS3/apps/crm2/Gemfile.workspace"
git -C "$WS3/atoms/atom-b" checkout -q VERSION

# a ticket's worktree of an app
"${HG[@]}" -C "$WS3/apps/shop" worktree add -q ../../worktrees/shop-7 -b ticket-7
rc=0; tool '' link atom_b --app worktrees/shop-7 > /dev/null || rc=$?
out=$(tool '' status --offline)
check "link --app worktrees/shop-7 links a worktree, status lists it, git sees nothing (rc $rc)" bash -c '
  [ "$0" -eq 0 ] && grep -qE "^worktrees/shop-7 .*linked: atom_b$" <<< "$1" && [ -z "$(git -C "$2" status --porcelain)" ]' "$rc" "$out" "$WS3/worktrees/shop-7"

# test --all
rc=0; out=$(tool '' test --all) || rc=$?
check "test --all runs every ATOM and app and fails naming the failing one (rc $rc)" bash -c '
  [ "$0" -eq 1 ] && [ "$(sed -n "/=== Summary/,\$p" <<< "$1" | sed -n "2,6p" | awk "{print \$1, \$2}" | tr "\n" ";")" = "atoms/atom-a passed;atoms/atom-b passed;apps/blog FAILED;apps/crm2 passed;apps/shop passed;" ] &&
  grep -q "failed: apps/blog$" <<< "$1"' "$rc" "$out"

# unlink
rc=0; out=$(tool '' unlink atom_a atom_b) || rc=$?
check "unlink atom_a atom_b succeeds in every linked app (rc $rc: $out)" [ "$rc" -eq 0 ]
for a in apps/shop apps/crm2 worktrees/shop-7; do check "$a has no Gemfile.workspace, lock or gemfile setting left" unlinked_files "../$a"; done
check "the apps are on the published gems again" bash -c '[ "$0$1" = "atom_a 1.0.0 atom_b 1.0.0 atom_a 1.0.0 atom_b 1.0.0 " ]' "$(versions shop)" "$(versions crm2)"
check "no warning is left" bash -c '! grep -q LINKED <<< "$0"' "$(in_dev "$WS3/apps/shop" 'bin/rails runner 1 2>&1')"
check "after all of it the real Gemfile and Gemfile.lock are byte-identical and git is clean" bash -c '[ "$0" = "$1" ] && [ -z "$2" ]' \
  "$(real_sums)" "$SUMS" "$(git -C "$WS3" status --porcelain --ignore-submodules=none)"
rc=0; out=$(tool '' unlink atom_a) || rc=$?
check "unlinking what is not linked says so, exit 0 (rc $rc)" bash -c '[ "$0" -eq 0 ] && grep -q "nothing to unlink" <<< "$1"' "$rc" "$out"

# ── add-app --new, add-atom --new (#92) ───────────────────────────────────────
echo "=== add-app --new, add-atom --new ==="
# Really generated (rails new with its installers, thecore:atom) and bundled from
# rubygems.org; the forges are the fakes. A thecore_generators version not
# published yet, which the app's Gemfile names, is served by a stand-in for
# rubygems.org (test/fixtures/gem-server) through a Bundler mirror in the
# container's HOME, only while it is needed.
GEN_VERSION=$("${DOCKER[@]}" run --rm "$DEV" cat /usr/share/thecore/workspace-tool/THECORE_GENERATORS_VERSION)
check "the image has exactly the thecore_generators Dockerfile.dev pins ($GEN_VERSION)" bash -c '
  [ "$0" = "$(sed -n "s/^ARG THECORE_GENERATORS_VERSION=//p" Dockerfile.dev)" ] && [ "$1" = "thecore_generators ($0)" ]' \
  "$GEN_VERSION" "$("${DOCKER[@]}" run --rm "$DEV" gem list -e thecore_generators)"
NEW_HOME=$WORK/new-home; mkdir -p "$NEW_HOME/.bundle"
if ! "${DOCKER[@]}" run --rm "$DEV" gem list -r -e -a thecore_generators | grep -qE "[( ]$GEN_VERSION[,)]"; then
  GEN_GEM=$REPO/build/thecore_generators-$GEN_VERSION.gem
  [ -f "$GEN_GEM" ] || { fail "thecore_generators $GEN_VERSION is not published: build it with bin/thecore-generators-gem <checkout>"; finish; exit 1; }
  GEMS=tw-tool-gems-$$
  "${DOCKER[@]}" run -d --name "$GEMS" --network "$NET" --network-alias gems -v "$REPO/test/fixtures/gem-server:/srv:ro" \
    -v "$GEN_GEM:/gems/thecore_generators-$GEN_VERSION.gem:ro" "$DEV" \
    ruby /srv/server.rb "/gems/thecore_generators-$GEN_VERSION.gem" > /dev/null
  CONTAINERS+=("$GEMS")
  printf -- '---\nBUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/: "http://gems:9292"\n' > "$NEW_HOME/.bundle/config"
fi
TW_OPTS=(--network "$NET" -e PGHOST=db -e PGUSER=postgres -e HOME="$NEW_HOME" "${FORGE_OPTS[@]}")
# a command in a folder of the Workspace, as the developer runs it in its devcontainer
in_ws() { local dir=$1; shift; "${DOCKER[@]}" run --rm -i --user "$(id -u):$(id -g)" -v "$WORK:$WORK" -w "$dir" "${GIT_ID[@]}" \
  "${TW_OPTS[@]}" -e BUNDLE_APP_CONFIG=.bundle "$DEV" bash -c "$1" < /dev/null; }
tw new ws-new > /dev/null
WS3=$WORK/ws-new; G3=(git -C "$WS3")
untouched() { [ -z "$("${G3[@]}" status --porcelain)" ] && [ "$("${G3[@]}" rev-list --count HEAD)" = 1 ] && [ ! -e "$WS3/apps/$1" ] && [ ! -e "$WS3/atoms/$1" ]; }

# refused before anything is written
rc=0; out=$(tw_in "$WS3" add-app --new shop 2>&1) || rc=$?
check "with no forge named anywhere it is a usage error saying where to name one (rc $rc)" \
  bash -c '[ "$0" -eq 2 ] && grep -q -- "--forge" <<< "$1" && grep -q WORKSPACE.md <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS3" add-app --new "Bad Name" --forge github --owner test-dev 2>&1) || rc=$?
check "a name that is no repo name is a usage error (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -q "Bad Name" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS3" add-app "$REMOTES/shop-app.git" --public 2>&1) || rc=$?
check "--public without --new is a usage error (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -q -- "--new" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS3" add-atom --new secret_atom --forge github --owner test-dev 2>&1) || rc=$?
check "a private ATOM with no gem server named is refused: never rubygems.org by default (rc $rc)" \
  bash -c '[ "$0" -eq 2 ] && grep -q "Gem servers" <<< "$1" && grep -q -- "--public" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS3" add-atom --new pub_atom --public --app shop --forge github --owner test-dev 2>&1) || rc=$?
check "add-atom --new --app is a usage error: a new ATOM edits no app (rc $rc)" bash -c '[ "$0" -eq 2 ] && grep -q -- "--app" <<< "$1"' "$rc" "$out"
rc=0; out=$(TW_OPTS+=(-e FAKE_GH_AUTH=none); tw_in "$WS3" add-app --new shop --forge github --owner test-dev 2>&1) || rc=$?
check "gh not logged in: it fails before generating anything (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "gh auth login" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS3" add-app --new shop --licence 'no/such licence' --forge github --owner test-dev 2>&1) || rc=$?
check "a failed generation leaves nothing behind (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q LICENCE <<< "$1"' "$rc" "$out"
check "after every refusal the Workspace is untouched" untouched shop

# a host app, on GitHub
reset_calls
rc=0; out=$(tw_in "$WS3" add-app --new shop-front --forge github --owner test-dev 2>&1) || rc=$?
APP=$WS3/apps/shop-front; app_bare=$FORGES/github/test-dev/shop-front.git
check "add-app --new shop-front succeeds (rc $rc: $(tail -15 <<< "$out"))" [ "$rc" -eq 0 ]
check "it is the App template's: slim CLAUDE.md, the standard database.yml, the alternative Gemfile ignored" bash -c '
  grep -q "^# CLAUDE.md — shop-front" "$0/CLAUDE.md" && grep -q "worktrees" "$0/config/database.yml" && grep -qx "/Gemfile.workspace" "$0/.gitignore" &&
  [ ! -e "$0/.devcontainer" ] && [ ! -e "$0/.thecore-template-version" ] && [ -x "$0/bin/jobs" ]' "$APP"
check "on the image's Rails" bash -c 'grep -qE "^    rails \($1\)" "$0/Gemfile.lock"' "$APP" \
  "$("${DOCKER[@]}" run --rm "$DEV" ruby -e 'puts Gem::Specification.find_all_by_name("rails").map(&:version).max')"
check "private, so proprietary" bash -c '[ ! -e "$0/MIT-LICENSE" ] && grep -rqi proprietary "$0/.github/workflows/ci.yml" "$0/CLAUDE.md"' "$APP"
check "with the CI of its forge" bash -c '[ -f "$0/.github/workflows/ci.yml" ] && [ ! -e "$0/.gitlab-ci.yml" ]' "$APP"
check "one commit on release/3, the developer's, naming the generators" bash -c '
  [ "$(git -C "$0" log --format="%s|%an <%ae>|%cn" release/3)" = "chore: new app shop-front from thecore_generators $1|Test Dev <dev@example.test>|Test Dev" ]' "$APP" "$GEN_VERSION"
check "its tree is clean and holds no installed gem and no key" bash -c '
  [ -z "$(git -C "$0" status --porcelain)" ] && [ -f "$0/config/master.key" ] && ! git -C "$0" ls-files | grep -qE "^(vendor/bundle|\.bundle)/|master.key"' "$APP"
check "the forge has that commit on release/3, its default branch" bash -c '
  [ "$(git --git-dir="$1" rev-parse release/3)" = "$(git -C "$0" rev-parse HEAD)" ] && [ "$2" = release/3 ]' "$APP" "$app_bare" \
  "$(forge_q 'calls.map { |c| c["body"] && c["body"]["default_branch"] }.compact.join(",")')"
check "a private repo" [ "$(forge_q 'calls.select { |c| c["endpoint"] == "user/repos" }.map { |c| c["body"].values_at("name", "private").join(" ") }.join(",")')" = "shop-front true" ]
check "release/3 takes pull requests only, for everybody, with every CI job green" \
  [ "$(forge_q 'calls.map { |c| c["body"] }.compact.select { |b| (b["rules"] || []).any? { |r| r["type"] == "pull_request" } }.map { |b| [b["bypass_actors"], b["rules"].find { |r| r["type"] == "required_status_checks" }["parameters"]["required_status_checks"].map { |c| c["context"] }.sort] }.inspect')" \
  = '[[[], ["Licences", "Lint", "Pins", "Practices", "SBOM", "Security", "test / Test suite", "test / Versions"]]]' ]
check "stable tags are protected and secret scanning is on" \
  [ "$(forge_q '[calls.count { |c| c["body"] && c["body"]["target"] == "tag" }, calls.count { |c| c["body"] && c["body"]["security_and_analysis"] }].join(" ")')" = "2 1" ]
check "it is the submodule apps/shop-front on release/3, from the forge" bash -c '
  [ "$(git -C "$0" config -f .gitmodules submodule.apps/shop-front.url)" = "$1" ] &&
  [ "$(git -C "$0" config -f .gitmodules submodule.apps/shop-front.branch)" = release/3 ] &&
  [ -f "$0/apps/shop-front/.git" ] && [ "$(git -C "$0/apps/shop-front" rev-parse --abbrev-ref "@{u}")" = origin/release/3 ]' "$WS3" "$app_bare"
check "in one umbrella commit, its tree clean" bash -c '
  [ "$(git -C "$0" log -1 --format=%s)" = "chore(workspace): add app shop-front" ] && [ "$(git -C "$0" rev-list --count HEAD)" = 2 ] &&
  [ -z "$(git -C "$0" status --porcelain)" ] && [ "$(git -C "$0" rev-parse HEAD:apps/shop-front)" = "$(git -C "$0/apps/shop-front" rev-parse HEAD)" ]' "$WS3"
check "its databases exist" bash -c '[[ " $0 " == *" shop_front_dev "* ]] && [[ " $0 " == *" shop_front_test "* ]]' "$(dbs)"
check "status shows it up to date: $(tw_in "$WS3" status 2>&1)" bash -c 'grep -q "apps/shop-front.*up to date" <<< "$0"' "$(tw_in "$WS3" status 2>&1)"
rc=0; out=$(in_ws "$APP" 'bin/rails db:prepare && bin/rails test && bundle exec rubocop' 2>&1) || rc=$?
check "its own suite and lint pass as generated (rc $rc: $(tail -5 <<< "$out" | tr '\n' ' '))" \
  bash -c '[ "$0" -eq 0 ] && grep -qE "^[1-9][0-9]* runs?, .* 0 failures, 0 errors" <<< "$1"' "$rc" "$out"
rc=0; out=$(tw_in "$WS3" add-app --new shop-front --forge github --owner test-dev 2>&1) || rc=$?
check "the same name again is refused, the app kept (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "already exists" <<< "$1" && [ -f "$2/Gemfile" ]' "$rc" "$out" "$APP"

# a private ATOM, on GitLab: forge and gem server from WORKSPACE.md
printf '\n## Forge\n\nURL: https://gitlab.example.test/acme/tools\n\n## Gem servers\n\n- **URL:** <https://gems.example.test/>\n' > "$WORK/declared.md"
sed -i -e '/^## Forge$/,/^## Repos$/{/^## Repos$/!d}' "$WS3/WORKSPACE.md" && sed -i "/^## Repos\$/{
r $WORK/declared.md
N
}" "$WS3/WORKSPACE.md"
"${G3[@]}" -c user.name=T -c user.email=t@example.test commit -qam "docs: forge and gem server"
cp "$APP/Gemfile" "$WORK/shop-front-Gemfile"
rm -f "$APP/db/schema.rb" # written by the db:prepare above
reset_calls
rc=0; out=$(tw_in "$WS3/atoms" add-atom --new stock-levels --forge gitlab --summary "Stock levels" --description "Reads stock levels" 2>&1) || rc=$?
ATOM=$WS3/atoms/stock_levels; atom_bare=$FORGES/gitlab/gitlab.example.test/acme/tools/stock_levels.git
check "add-atom --new stock-levels succeeds, named stock_levels as its gem (rc $rc: $(tail -15 <<< "$out"))" bash -c '[ "$0" -eq 0 ] && [ -f "$1/stock_levels.gemspec" ]' "$rc" "$ATOM"
check "in the forge group WORKSPACE.md names, private" \
  [ "$(forge_q 'calls.select { |c| c["endpoint"] == "projects" }.map { |c| [c["host"], *c["body"].values_at("name", "visibility")].join(" ") }.join(",")')" = "gitlab.example.test stock_levels private" ]
check "merge requests need a green pipeline and nobody pushes to release/3" \
  [ "$(forge_q '[calls.any? { |c| c["body"] && c["body"]["only_allow_merge_if_pipeline_succeeds"] }, calls.select { |c| c["method"] == "POST" && c["endpoint"].end_with?("protected_branches") }.map { |c| c["body"].values_at("name", "push_access_level") }].inspect')" = '[true, [["release/3", 0]]]' ]
check "a private gem server still needs its API key in the CI secrets, and no trusted publisher is mentioned" bash -c '
  grep -q "API key" <<< "$0" && ! grep -q "trusted publisher" <<< "$0"' "$out"
check "with the CI of its forge, publishing to the private gem server" bash -c '
  [ ! -e "$0/.github" ] && grep -qx "  ATOM_CI_PUBLISH_TARGET: https://gems.example.test/" "$0/.gitlab-ci.yml" &&
  grep -q "allowed_push_host.*https://gems.example.test.$" "$0/stock_levels.gemspec"' "$ATOM"
check "its gemspec has the developer, the summary and its page" bash -c '
  for t in "Test Dev" dev@example.test "Stock levels" "Reads stock levels" https://gitlab.example.test/acme/tools/stock_levels; do grep -qE ".$t." "$0/stock_levels.gemspec" || exit 1; done' "$ATOM"
check "the forge has its one commit on release/3" [ "$(git --git-dir="$atom_bare" rev-parse release/3)" = "$(git -C "$ATOM" rev-parse HEAD)" ]
check "it is the submodule atoms/stock_levels, in one umbrella commit" bash -c '
  [ "$(git -C "$0" config -f .gitmodules submodule.atoms/stock_levels.branch)" = release/3 ] && [ -z "$(git -C "$0" status --porcelain)" ] &&
  [ "$(git -C "$0" log -1 --format=%s)" = "chore(workspace): add ATOM stock_levels" ]' "$WS3"
check "no app's Gemfile is touched" cmp -s "$WORK/shop-front-Gemfile" "$APP/Gemfile"
check "its databases exist" bash -c '[[ " $0 " == *" stock_levels_dev "* ]]' "$(dbs)"
rc=0; out=$(in_ws "$ATOM" 'bundle install --quiet && (cd test/dummy && bin/rails db:prepare) && bundle exec rake test && rubocop' 2>&1) || rc=$?
check "its own suite and lint pass as generated (rc $rc: $(tail -5 <<< "$out" | tr '\n' ' '))" \
  bash -c '[ "$0" -eq 0 ] && grep -qE "^[1-9][0-9]* runs?, .* 0 failures, 0 errors" <<< "$1"' "$rc" "$out"

# an ATOM on a Thecore one: the only app gives the versions, and its Dummy app,
# written for the dependency, boots
rc=0; out=$(tw_in "$WS3" add-atom --new pub_dep --public --with thecore_ui_rails_admin --owner https://github.com/test-dev 2>&1) || rc=$?
want=$(sed -nE 's/^    thecore_ui_rails_admin \(([0-9]+\.[0-9]+).*/~> \1/p' "$APP/Gemfile.lock")
check "add-atom --new --with thecore_ui_rails_admin declares it at the app's version, $want (rc $rc: $(tail -3 <<< "$out" | tr '\n' ' '))" bash -c '
  [ "$0" -eq 0 ] && [ -n "$2" ] && grep -qE "add_dependency .thecore_ui_rails_admin., .$2.$" "$1/pub_dep.gemspec"' "$rc" "$WS3/atoms/pub_dep" "$want"
check "and changes nothing in the app" cmp -s "$WORK/shop-front-Gemfile" "$APP/Gemfile"
rc=0; out=$(in_ws "$WS3/atoms/pub_dep" 'bundle install --quiet && (cd test/dummy && bin/rails db:prepare && bin/rails runner "Rails.application.eager_load!; puts %(booted with #{Ability.name} and #{ApplicationCable::Connection.name})") && bundle exec rake test' 2>&1) || rc=$?
out=$(grep -E "booted with|runs, |rror" <<< "$out" | tail -20) # all of it, with the migrations' log, is longer than an argument may be
check "its Dummy app boots, eager loaded, and its suite passes (rc $rc: $(tail -5 <<< "$out" | tr '\n' ' '))" \
  bash -c '[ "$0" -eq 0 ] && grep -qF "booted with Ability and ApplicationCable::Connection" <<< "$1" && grep -qE "^[1-9][0-9]* runs?, .* 0 failures, 0 errors" <<< "$1"' "$rc" "$out"

# its first migration: CI creates an empty test database and only the committed
# schema.rb of the Dummy app fills it (the guide's creating/new-atom.md)
mkdir -p "$WS3/atoms/pub_dep/db/migrate"
printf 'class CreateThings < ActiveRecord::Migration[8.1]\n  def change = create_table(:things)\nend\n' > "$WS3/atoms/pub_dep/db/migrate/20260101000000_create_things.rb"
printf 'require "test_helper"\nclass ThingsTest < ActiveSupport::TestCase\n  test("table") { assert ActiveRecord::Base.connection.table_exists?(:things) }\nend\n' > "$WS3/atoms/pub_dep/test/things_test.rb"
rc=0; out=$(in_ws "$WS3/atoms/pub_dep" '(cd test/dummy && bin/rails db:migrate > /dev/null) || exit 1
  ci() { export RAILS_ENV=test; (cd test/dummy && DISABLE_DATABASE_ENVIRONMENT_CHECK=1 bin/rails db:drop db:create) > /dev/null 2>&1; bundle exec rake test > /dev/null 2>&1; echo "$1 $?"; }
  ci with; mv test/dummy/db/schema.rb /tmp/; ci without; mv /tmp/schema.rb test/dummy/db/' 2>&1) || rc=$?
check "an ATOM with migrations needs its Dummy app's schema.rb, which git does not ignore (rc $rc: $(tail -2 <<< "$out" | tr '\n' ' '))" bash -c '
  [ "$0" -eq 0 ] && grep -qx "with 0" <<< "$1" && grep -qE "^without [1-9]" <<< "$1" && ! git -C "$2" check-ignore -q test/dummy/db/schema.rb' "$rc" "$out" "$WS3/atoms/pub_dep"

# a public ATOM, on GitHub
reset_calls
rc=0; out=$(tw_in "$WS3" add-atom --new pub_atom --public --owner https://github.com/test-dev 2>&1) || rc=$?
check "add-atom --new --public: a public repo, published to rubygems.org (rc $rc: $(tail -3 <<< "$out" | tr '\n' ' '))" bash -c '
  [ "$0" -eq 0 ] && [ "$2" = "pub_atom false" ] && grep -q "publish-target: rubygems$" "$1/.github/workflows/gempush.yml" && grep -q "https://rubygems.org" "$1/pub_atom.gemspec"' \
  "$rc" "$WS3/atoms/pub_atom" "$(forge_q 'calls.select { |c| c["endpoint"] == "user/repos" }.map { |c| c["body"].values_at("name", "private").join(" ") }.join(",")')"
# RubyGems trusted publishing (#108): no secret, and the exact pending trusted publisher to register
check "its CI passes no secret: RubyGems trusted publishing" bash -c '! grep -q "secrets\." "$0/.github/workflows/gempush.yml"' "$WS3/atoms/pub_atom"
check "it says which pending trusted publisher to register, with the exact values, and needs no API key" bash -c '
  t=$(tr -s " \n" "  " <<< "$0")
  for v in "no API key" "https://rubygems.org/profile/oidc/pending_trusted_publishers" "gem name pub_atom, repository owner test-dev, repository name pub_atom, workflow repository gabrieletassoni/thecore, workflow file atom-ci.yml, no environment" "rubygems-owner"; do
    grep -qF "$v" <<< "$t" || { echo "missing: $v"; exit 1; }; done
  ! grep -q "API key from the repo" <<< "$t"' "$out"
check "its merges need every job of the line's workflow" \
  [ "$(forge_q 'calls.map { |c| c["body"] }.compact.flat_map { |b| b["rules"] || [] }.select { |r| r["type"] == "required_status_checks" }.flat_map { |r| r["parameters"]["required_status_checks"].map { |c| c["context"] } }.sort.inspect')" \
  = '["atom-ci / Licences", "atom-ci / Lint", "atom-ci / Pins", "atom-ci / Practices", "atom-ci / SBOM", "atom-ci / Security", "atom-ci / Test suite", "atom-ci / Versions"]' ]
rc=0; out=$(tw_in "$WS3" add-app --new ws-gh --owner https://github.com/test-dev 2>&1) || rc=$?
check "a name taken on the forge: fails, the app kept out of the Workspace, saying what to do (rc $rc)" bash -c '
  [ "$0" -eq 1 ] && grep -q "already exists" <<< "$1" && grep -q "remove apps/ws-gh" <<< "$1" && [ -d "$2/apps/ws-gh" ] && ! grep -q ws-gh "$2/.gitmodules"' "$rc" "$out" "$WS3"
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
    && printf 'new in the next version\n' > /usr/share/thecore/workspace-template/owned/WORKSPACE.next \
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
  # -L: in a devcontainer the socket is a link, whose own group is not the socket's (#138)
  TW_OPTS=(-v "$SOCK:$SOCK" --group-add "$(stat -Lc %g "$SOCK")"
    -e THECORE_WORKSPACE_DEV_IMAGE="$UP_REPO" -e THECORE_WORKSPACE_TAGS_URL="$WORK/tags.json")

  DEV_SAVED=$DEV; DEV=$UP_DEV
  tw new ws-up > /dev/null 2>&1
  UWS=$WORK/ws-up; UG=(git -C "$UWS")
  printf 'HOST_USER=me\n' > "$UWS/.devcontainer/.env"
  printf '\nOur own notes.\n' >> "$UWS/WORKSPACE.md"
  "${UG[@]}" add WORKSPACE.md && "${UG[@]}" -c user.name=T -c user.email=t@example.test commit -qm "docs: our notes"
  "${UG[@]}" rm -q docs/adr/.gitkeep companions/.gitkeep && "${UG[@]}" -c user.name=T -c user.email=t@example.test commit -qm "chore: no empty folders"
  printf '*.local\n' >> "$UWS/.gitignore" && "${UG[@]}" -c user.name=T -c user.email=t@example.test commit -qam "chore: ignore local files"
  echo mine > "$UWS/.devcontainer/mine.local"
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
  check "a file git ignores in a generated folder is kept" [ "$(cat "$UWS/.devcontainer/mine.local" 2> /dev/null)" = mine ]
  check "a layout folder's .gitkeep removed on purpose does not come back" bash -c '[ ! -e "$0/docs/adr/.gitkeep" ] && [ ! -e "$0/companions/.gitkeep" ]' "$UWS"
  check "a Workspace-owned file new in that version is created, in the update's commit" bash -c '
    git -C "$0" show --name-only --format= HEAD | grep -qx WORKSPACE.next' "$UWS"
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
  # files added next to the generated ones, committed or not, and edits to
  # .gitignore's generated block: an update would lose them
  refused() { # refused <what> <file named>
    local rc=0 out before; before=$("${UG[@]}" status --porcelain)
    out=$(tw_in "$UWS" update --to "$UP_NEXT" 2>&1) || rc=$?
    check "$1: update refuses naming it and changes nothing (rc $rc)" bash -c '
      [ "$0" -eq 1 ] && grep -qF "$1" <<< "$2" && [ "$3" = "$4" ]' "$rc" "$2" "$out" "$before" "$("${UG[@]}" status --porcelain)"
  }
  echo '#!/bin/bash' > "$UWS/.devcontainer/my setup.sh"
  refused "a file added in .devcontainer/" ".devcontainer/my setup.sh"
  rm "$UWS/.devcontainer/my setup.sh"
  echo '# Our page' > "$UWS/docs/guide/rules/our-page.md" && "${UG[@]}" add docs/guide
  "${UG[@]}" -c user.name=T -c user.email=t@example.test commit -qm "docs: our page" -- docs/guide
  refused "a page added to the guide and committed" docs/guide/rules/our-page.md
  "${UG[@]}" rm -q docs/guide/rules/our-page.md && "${UG[@]}" -c user.name=T -c user.email=t@example.test commit -qm "docs: no page" -- docs/guide
  sed -i '/^# END thecore-workspace/i /my-ignored-file' "$UWS/.gitignore"
  refused "a line added in .gitignore's generated block" ".gitignore (its thecore-workspace block)"
  "${UG[@]}" checkout -q -- .gitignore
  echo /elsewhere >> "$UWS/.gitignore"
  rc=0; out=$(tw_in "$UWS" update 2>&1) || rc=$?
  check "a line outside the block is the Workspace's own: update goes on (rc $rc: $(tail -1 <<< "$out"))" [ "$rc" -eq 0 ]

  rc=0; out=$(tw_in "$UWS" update --to 4.2100.1.1 2>&1) || rc=$?
  check "a version of another major is refused (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -qi major <<< "$1"' "$rc" "$out"
  rc=0; out=$(tw_in "$UWS" update --to not-a-version 2>&1) || rc=$?
  check "a malformed version is a usage error (rc $rc)" [ "$rc" -eq 2 ]
  rc=0; out=$(tw_in "$WORK" update 2>&1) || rc=$?
  check "outside a Workspace update fails saying so (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -qi stamp <<< "$1"' "$rc" "$out"
  TW_OPTS=(); DEV=$DEV_SAVED
fi

finish
