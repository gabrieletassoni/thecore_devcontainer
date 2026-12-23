#!/bin/bash
# End-to-end suite of the Workspace template (#82, spec #75): a Workspace
# rendered by the dev image's renderer (/usr/bin/thecore-workspace-render.sh)
# into a temporary folder, with local fixture repos as submodules, then brought
# up for real with the devcontainer CLI.
# Usage: bash test/workspace.sh
#   DEV_IMAGE=<tag>    use an already built dev image instead of building Dockerfile.dev
#   DEVCONTAINER=<cmd> the devcontainer CLI (default: npx -y @devcontainers/cli@0)
#   DOCKER="sudo docker" or a plain daemon; without one the suite is skipped.
# The host side runs with a throwaway HOME (fake gh/glab/claude/ssh logins), so
# none of the developer's real credentials reach the test container.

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
read -r -a DEVCONTAINER <<< "${DEVCONTAINER:-npx -y @devcontainers/cli@0}"

# The Workspace is bind-mounted at its own path, so it must be a host path
# (mktemp's /tmp is one on a Linux host).
WORK=$(mktemp -d)
NAME=tw-test-$$
WS=$WORK/ws/$NAME
FAKE_HOME=$WORK/home
TAGS=()
REAL_HOME=$HOME
cleanup() {
  local projects p
  projects=$("${DOCKER[@]}" ps -a --filter "label=devcontainer.local_folder=$WS" \
    --format '{{.Label "com.docker.compose.project"}}' 2> /dev/null | sort -u)
  for p in $projects; do
    "${DOCKER[@]}" compose -p "$p" down -v --remove-orphans > /dev/null 2>&1 || true
    "${DOCKER[@]}" images --format '{{.Repository}}:{{.Tag}}' | grep -E "^(vsc-)?$p[-_]" \
      | xargs -r "${DOCKER[@]}" rmi -f > /dev/null 2>&1 || true
  done
  for t in "${TAGS[@]}"; do "${DOCKER[@]}" rmi -f "$t" > /dev/null 2>&1 || true; done
  # files the container created are the host user's: plain rm works
  rm -rf "$WORK" 2> /dev/null || true
}
trap cleanup EXIT

# ── the dev image ─────────────────────────────────────────────────────────────
if [ -n "${DEV_IMAGE:-}" ]; then
  DEV=$DEV_IMAGE
else
  DEV=thecore-test/workspace-dev:$$; TAGS+=("$DEV")
  CTX=$WORK/ctx; mkdir -p "$CTX"
  git ls-files -z --cached --others --exclude-standard | grep -zv '^submodules/' | xargs -0 cp --parents -t "$CTX"
  mkdir -p "$CTX/build"
  [ -f build/thecore.vsix ] && cp build/thecore.vsix "$CTX/build/" || : > "$CTX/build/thecore.vsix"
  [ -f build/thecore-version.txt ] && cp build/thecore-version.txt "$CTX/build/" || echo 0.0.0 > "$CTX/build/thecore-version.txt"
  echo "building the dev image (Dockerfile.dev)..."
  if ! DOCKER_BUILDKIT=1 "${DOCKER[@]}" build -q -f "$CTX/Dockerfile.dev" -t "$DEV" "$CTX" > "$WORK/dev-build.log" 2>&1; then
    fail "the dev image builds: $(tail -20 "$WORK/dev-build.log")"; finish; exit 1
  fi
fi

# The renderer as a developer runs it: inside the dev image, as themselves.
render() {
  "${DOCKER[@]}" run --rm -i --user "$(id -u):$(id -g)" -v "$WORK:$WORK" "$DEV" \
    thecore-workspace-render.sh "$@" < /dev/null
}

# ── renderer ──────────────────────────────────────────────────────────────────
echo "=== thecore-workspace-render.sh ==="
rc=0; out=$(render 2>&1) || rc=$?
check "with no arguments it fails with a usage line, asking nothing (rc $rc)" \
  bash -c '[ "$0" -ne 0 ] && grep -qi usage <<< "$1"' "$rc" "$out"
rc=0; render "$WORK/bad" "Not A Name" 3 > /dev/null 2>&1 || rc=$?
check "a Workspace name that is not a compose project name is refused (rc $rc)" [ "$rc" -ne 0 ]
rc=0; render "$WORK/bad" ok-name three > /dev/null 2>&1 || rc=$?
check "a non-numeric major is refused (rc $rc)" [ "$rc" -ne 0 ]
check "nothing is written when refused" [ ! -e "$WORK/bad" ]

mkdir -p "$WORK/ws"
rc=0; out=$(render "$WS" "$NAME" 3 2>&1) || rc=$?
check "renders into a new folder (rc $rc: $out)" [ "$rc" -eq 0 ]

for d in apps atoms companions worktrees docs/adr .devcontainer; do
  check "layout folder $d/" [ -d "$WS/$d" ]
done
for f in .devcontainer/Dockerfile .devcontainer/devcontainer.json .devcontainer/docker-compose.yml \
  .devcontainer/Dockerfile.dockerignore CLAUDE.md .gitignore \
  WORKSPACE.md WORKSPACE.compose.yml WORKSPACE.packages GLOSSARY.md; do
  check "writes $f" [ -s "$WS/$f" ]
done
check "copies the canonical host identity capture" cmp -s "$WS/.devcontainer/host-identity.sh" .devcontainer/host-identity.sh
check "copies the canonical stale-container heal" cmp -s "$WS/.devcontainer/heal-stale-containers.sh" .devcontainer/heal-stale-containers.sh
check "no placeholder is left" bash -c '! grep -rqE "\{\{[A-Z_]+\}\}" "$0"' "$WS"
check "the derived image starts from the major's dev image" \
  grep -q "vscode-devcontainers-thecore:3" "$WS/.devcontainer/Dockerfile"
check "the derived image runs the rename with the host identity" \
  grep -q 'thecore-host-user.sh "${HOST_USER}" "${HOST_UID}" "${HOST_GID}" "${HOST_HOME}"' "$WS/.devcontainer/Dockerfile"
check "the compose project is named after the Workspace" grep -qx "name: $NAME" "$WS/.devcontainer/docker-compose.yml"
check "WORKSPACE.compose.yml is in the compose file list" grep -q '"../WORKSPACE.compose.yml"' "$WS/.devcontainer/devcontainer.json"
check "CLAUDE.md says it is generated and imports WORKSPACE.md" \
  bash -c 'grep -qi "never edit" "$0/CLAUDE.md" && grep -qx "@WORKSPACE.md" "$0/CLAUDE.md"' "$WS"
check "WORKSPACE.md has its sections" bash -c 'for s in Tracker Forge "Gem servers" Repos Customers; do grep -qx "## $s" "$0/WORKSPACE.md" || exit 1; done' "$WS"

# the shared CLAUDE.md, the rule pages it imports and the seeded glossary (#85)
RULES=(branching-and-tags release-channels supported-majors cra-and-security-by-design secrets
  conventional-commits-and-semver batched-releases full-ci latest-rails agent-first-human-complete
  repo-claude-md)
for r in "${RULES[@]}"; do
  check "the guide's rule page $r is in docs/guide/rules/" [ -s "$WS/docs/guide/rules/$r.md" ]
done
# Claude Code's imports: an @path token outside code spans and fences.
imports() { sed '/^```/,/^```/d' "$1" | sed 's/`[^`]*`//g' | grep -oE '(^|[[:space:]])@[^[:space:]]+' | sed 's/^[[:space:]]*@//'; }
mapfile -t IMPORTS < <(imports "$WS/CLAUDE.md")
check "CLAUDE.md imports something (${#IMPORTS[@]} imports)" [ "${#IMPORTS[@]}" -gt 0 ]
for i in "${IMPORTS[@]}"; do
  check "CLAUDE.md's import $i resolves" [ -f "$WS/$i" ]
  check "CLAUDE.md's import $i is WORKSPACE.md or a rule page" \
    bash -c '[ "$0" = WORKSPACE.md ] || [[ "$0" =~ ^docs/guide/rules/[a-z0-9-]+\.md$ ]]' "$i"
done
for f in "$WS"/docs/guide/rules/*.md; do
  rel=${f#"$WS/"}
  check "CLAUDE.md imports the rule page $rel" bash -c 'printf "%s\n" "${@:1}" | grep -qx "$0"' "$rel" "${IMPORTS[@]}"
  check "the rule page $rel imports nothing" [ -z "$(imports "$f")" ]
done
check "CLAUDE.md's agent section: /ask-matt first" grep -q '/ask-matt' "$WS/CLAUDE.md"
check "CLAUDE.md's agent section: own MR merged on green and a clean /code-review" \
  bash -c 'grep -qi "merge" "$0" && grep -q "/code-review" "$0"' "$WS/CLAUDE.md"
check "CLAUDE.md's agent section: never a stable host-app tag" grep -qi 'never create a stable host-app tag' "$WS/CLAUDE.md"
check "CLAUDE.md gives the layout with a pointer to the guide" \
  bash -c 'grep -q "^apps/<host-app>/" "$0" && grep -q "docs/guide/" "$0"' "$WS/CLAUDE.md"
for t in Workspace "Host app" ATOM Companion "Workspace guide"; do
  check "GLOSSARY.md is seeded with the term $t" grep -q "^\*\*$t\*\*" "$WS/GLOSSARY.md"
done

# the umbrella repo with fixture submodules: two host apps (one with a dash)
# and one ATOM
fixture() {
  local dir=$WORK/fixtures/$1
  mkdir -p "$dir" && git -C "$dir" init -q -b release/3
  echo "# $1" > "$dir/README.md"
  git -C "$dir" add . && git -C "$dir" -c user.name=t -c user.email=t@t commit -qm init
}
G=(git -C "$WS" -c user.name=t -c user.email=t@t -c protocol.file.allow=always)
"${G[@]}" init -q -b release/3
for f in shop-app crm atom_one; do fixture "$f"; done
"${G[@]}" submodule add -q -b release/3 "$WORK/fixtures/shop-app" apps/shop-app
"${G[@]}" submodule add -q -b release/3 "$WORK/fixtures/crm" apps/crm
"${G[@]}" submodule add -q -b release/3 "$WORK/fixtures/atom_one" atoms/atom_one
"${G[@]}" add -A && "${G[@]}" commit -qm "Workspace"
mkdir -p "$WS/worktrees/shop-app-42" && touch "$WS/worktrees/shop-app-42/file" \
  "$WS/Gemfile.workspace" "$WS/Gemfile.workspace.lock" "$WS/.devcontainer/.env"
check "the umbrella ignores worktrees/, .devcontainer/.env and the alternative Gemfile pair" \
  [ -z "$("${G[@]}" status --porcelain)" ]
rm -f "$WS/Gemfile.workspace" "$WS/Gemfile.workspace.lock" "$WS/.devcontainer/.env"

# ── devcontainer up ───────────────────────────────────────────────────────────
echo "=== devcontainer up ==="
# A throwaway host HOME with logins to mount; ~/.config/glab-cli and
# ~/.claude.json are missing on purpose (initializeCommand creates them).
mkdir -p "$FAKE_HOME/.claude" "$FAKE_HOME/.config/gh" "$FAKE_HOME/.ssh" "$FAKE_HOME/.docker"
echo marker > "$FAKE_HOME/.config/gh/hosts.yml"
echo marker > "$FAKE_HOME/.ssh/known_hosts"
echo '{}' > "$FAKE_HOME/.docker/config.json"
run_dc() {
  HOME=$FAKE_HOME DOCKER_CONFIG=${DOCKER_CONFIG:-$REAL_HOME/.docker} \
    npm_config_cache=${npm_config_cache:-$REAL_HOME/.npm} THECORE_DEV_IMAGE=$DEV \
    "${DEVCONTAINER[@]}" "$@"
}
rc=0; run_dc up --workspace-folder "$WS" > "$WORK/up.log" 2>&1 || rc=$?
check "devcontainer up succeeds (rc $rc: $(tail -5 "$WORK/up.log" | tr '\n' ' '))" [ "$rc" -eq 0 ]
if [ "$rc" -ne 0 ]; then finish; exit 1; fi

inside() { run_dc exec --workspace-folder "$WS" bash -c "$1" 2> /dev/null; }
check "the user is the host user ($(inside whoami))" [ "$(inside whoami)" = "$(id -un)" ]
check "uid:gid are the host's ($(inside 'echo $(id -u):$(id -g)'))" [ "$(inside 'echo $(id -u):$(id -g)')" = "$(id -u):$(id -g)" ]
check "HOME is the host's HOME ($(inside 'echo $HOME'))" [ "$(inside 'echo $HOME')" = "$FAKE_HOME" ]
check "the Workspace is at the host's absolute path ($(inside pwd))" [ "$(inside pwd)" = "$WS" ]
check "the submodules are there" [ "$(inside 'cat apps/shop-app/README.md atoms/atom_one/README.md')" = "# shop-app
# atom_one" ]
inside 'touch created-inside' || true
check "a file created inside is the host user's on the host" \
  [ "$(stat -c %u:%g "$WS/created-inside" 2> /dev/null)" = "$(id -u):$(id -g)" ]
check "the gh login is mounted at the same path" [ "$(inside 'cat ~/.config/gh/hosts.yml')" = marker ]
ssh_rc=0; inside 'touch ~/.ssh/x' || ssh_rc=$?
check "~/.ssh is mounted, read-only" [ "$(inside 'cat ~/.ssh/known_hosts')" = marker -a "$ssh_rc" -ne 0 ]
check "the glab login, ~/.claude, ~/.claude.json and ~/.docker/config.json are mounted" \
  inside 'test -d ~/.config/glab-cli && test -d ~/.claude && test -f ~/.claude.json && test -f ~/.docker/config.json'
check "~/.config is the user's (mounts did not make it root's)" inside 'touch ~/.config/x'
check "initializeCommand captured the identity in .devcontainer/.env" \
  grep -qx "HOST_USER=$(id -un)" "$WS/.devcontainer/.env"

# ── re-render ─────────────────────────────────────────────────────────────────
echo "=== re-render ==="
FRESH=$WORK/fresh/$NAME; mkdir -p "$WORK/fresh"; render "$FRESH" "$NAME" 3 > /dev/null
for f in WORKSPACE.md WORKSPACE.compose.yml WORKSPACE.packages GLOSSARY.md; do echo "# edited by the Workspace" >> "$WS/$f"; done
echo "# 1. A decision" > "$WS/docs/adr/0001-a-decision.md"
echo "# hand edit" >> "$WS/.devcontainer/devcontainer.json"
echo "# hand edit" >> "$WS/CLAUDE.md"
echo "# hand edit" >> "$WS/docs/guide/rules/secrets.md"
touch "$WS/docs/guide/rules/stray.md"
touch "$WS/.devcontainer/stray"
sed -i 's|^/worktrees/$|# removed by hand|' "$WS/.gitignore"
echo "/my-own-ignore" >> "$WS/.gitignore"
cp -p "$WS/.devcontainer/.env" "$WORK/env.before"
(cd "$WS" && find WORKSPACE.* GLOSSARY.md docs/adr -type f -exec md5sum {} + | sort) > "$WORK/owned.before"

rc=0; render "$WS" "$NAME" 3 > /dev/null 2>&1 || rc=$?
check "re-renders an existing Workspace (rc $rc)" [ "$rc" -eq 0 ]
check "the generated .devcontainer/ is rewritten (hand edit and stray file gone)" \
  diff -r -x .env "$FRESH/.devcontainer" "$WS/.devcontainer"
check "CLAUDE.md is rewritten" cmp -s "$FRESH/CLAUDE.md" "$WS/CLAUDE.md"
check "the generated docs/guide/ is rewritten (hand edit and stray page gone)" diff -r "$FRESH/docs/guide" "$WS/docs/guide"
check "the host's .devcontainer/.env is kept" cmp -s "$WORK/env.before" "$WS/.devcontainer/.env"
check "the Workspace-owned files are untouched" \
  diff "$WORK/owned.before" <(cd "$WS" && find WORKSPACE.* GLOSSARY.md docs/adr -type f -exec md5sum {} + | sort)
check "the managed .gitignore block is restored, once" \
  bash -c '[ "$(grep -cx "/worktrees/" "$0/.gitignore")" = 1 ] && [ "$(grep -c "BEGIN thecore-workspace" "$0/.gitignore")" = 1 ]' "$WS"
check "lines outside the managed block are kept" grep -qx "/my-own-ignore" "$WS/.gitignore"
snapshot() { (cd "$WS" && find . -path ./.git -prune -o -path "./apps/*" -prune -o -path "./atoms/*" -prune -o -type f -print0 | sort -z | xargs -0 md5sum); }
before=$(snapshot); render "$WS" "$NAME" 3 > /dev/null 2>&1 || true
check "rendering twice changes nothing" [ "$before" = "$(snapshot)" ]

finish
