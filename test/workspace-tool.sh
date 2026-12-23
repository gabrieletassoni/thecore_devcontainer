#!/bin/bash
# End-to-end suite of thecore-workspace (spec #76): the tool driven as a user
# drives it, inside containers of the locally built dev image, checking what the
# user sees (files on disk, git state, help text, databases).
# Usage: bash test/workspace-tool.sh
#   DEV_IMAGE=<tag>  use an already built dev image instead of building Dockerfile.dev
#   DOCKER="sudo docker" or a plain daemon; without one the suite is skipped.
# Each later command (#89-#91) adds its own section below.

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
for c in new add-app add-atom add-companion sync status update db help; do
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
for c in new add-app add-atom add-companion sync status update db help; do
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
