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
# The dev image's shell exports it (thecore_test), and it wins over the compose file's `name:`: run from
# a Workspace's terminal, app and db would start in a project that is not this suite's.
unset COMPOSE_PROJECT_NAME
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
# (mktemp's /tmp is one on a Linux host). In a Workspace's container /tmp is not:
# run with TMPDIR set to a folder under the Workspace's worktrees/.
WORK=$(mktemp -d)
NAME=tw-test-$$
WS=$WORK/ws/$NAME
FAKE_HOME=$WORK/home
TAGS=()
REAL_HOME=$HOME
cleanup() {
  # this suite's own project and no other: `down -v` deletes volumes
  "${DOCKER[@]}" compose -p "$NAME" down -v --remove-orphans > /dev/null 2>&1 || true
  "${DOCKER[@]}" images --format '{{.Repository}}:{{.Tag}}' | grep -E "^(vsc-)?$NAME[-_]" \
    | xargs -r "${DOCKER[@]}" rmi -f > /dev/null 2>&1 || true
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
  # a thecore_generators version not on rubygems.org yet: the gem bin/thecore-generators-gem built
  cp build/thecore_generators-*.gem "$CTX/build/" 2> /dev/null || true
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
check "WORKSPACE.compose.yml is created with an empty services map" grep -qx 'services: {}' "$WS/WORKSPACE.compose.yml"

# the dev tools come from features, each pinned by major and locked (#84)
DCJ=$WS/.devcontainer/devcontainer.json LOCK=$WS/.devcontainer/devcontainer-lock.json
nocomments() { sed -E 's|^[[:space:]]*//.*||' "$1"; }
mapfile -t FEATURES < <(nocomments "$DCJ" | grep -oE '"ghcr\.io/[^"]+"[[:space:]]*:' | grep -oE 'ghcr\.io/[^"]+')
for f in devcontainers/features/docker-outside-of-docker devcontainers/features/common-utils \
  devcontainers-extra/features/apt-packages devcontainers/features/node devcontainers/features/github-cli \
  devcontainers/features/python devcontainers-extra/features/claude-code; do
  check "feature $f is there, pinned by major" bash -c 'printf "%s\n" "${@:1}" | grep -qxE "ghcr\.io/$0:[0-9]+"' "$f" "${FEATURES[@]}"
done
check "a glab feature is there, pinned by major" bash -c 'printf "%s\n" "$@" | grep -qE "/(glab|gitlab-cli):[0-9]+$"' _ "${FEATURES[@]}"
ODOOLY=$(nocomments "$DCJ" | sed -nE 's/.*"toolsToInstall": *"odooly==([^",]*)".*/\1/p')
check "Odooly is pinned to an exact version ($ODOOLY)" bash -c '[[ "$0" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]' "$ODOOLY"
# one inotify watch per folder: without these a Workspace with many apps goes
# over the host's limit and VS Code stops watching files (#140)
WATCHER_EXCLUDE=$(nocomments "$DCJ" | sed -n '/"files.watcherExclude": *{/,/}/p')
for g in '**/vendor/bundle/**' '**/tmp/**' '**/node_modules/**'; do
  check "VS Code does not watch $g" grep -qF "\"$g\": true" <<< "$WATCHER_EXCLUDE"
done
check "the generated devcontainer-lock.json exists" [ -s "$LOCK" ]
for f in "${FEATURES[@]}"; do
  check "feature $f is pinned by major and locked" bash -c '[[ "$0" =~ :[0-9]+$ ]] && grep -qF "\"$0\": {" "$1"' "$f" "$LOCK"
done
check "common-utils never touches a user and installs no zsh" \
  bash -c 'grep -q "\"username\": \"none\"" "$0" && grep -q "\"installZsh\": false" "$0"' "$DCJ"
APT=$(grep -oE '"packages": *"[^"]*"' "$DCJ" | sed -E 's/.*: *"//; s/"$//' || true)
for x in strace ncdu psmisc net-tools man-db; do
  check "apt-packages installs $x ($APT)" bash -c '[[ ",$1," == *",$0,"* ]]' "$x" "$APT"
done
for e in Shopify.ruby-lsp misogi.ruby-rubocop timonwong.shellcheck foxundermoon.shell-format \
  rogalmic.bash-debug gabrieletassoni.thecore Anthropic.claude-code; do
  check "VS Code extension $e is listed" grep -q "\"$e\"" "$DCJ"
done
for e in ms-python.python ms-python.vscode-pylance ms-python.autopep8; do
  check "the python feature's VS Code extension $e is left out" grep -q "\"-$e\"" "$DCJ"
done
check "no socket-gid script in a Workspace (docker-outside-of-docker aligns the group)" \
  bash -c '[ ! -e "$0/.devcontainer/docker-socket-gid.sh" ] && ! grep -q "group_add\|docker.sock" "$0/.devcontainer/docker-compose.yml"' "$WS"
# The Workspace's own extensions, as a Workspace would write them: an extra
# environment variable for app, one small Debian package (with a comment and an
# empty line the install ignores).
cat > "$WS/WORKSPACE.compose.yml" <<'YAML'
services:
  app:
    environment:
      TW_EXTENSION_VARIABLE: from-workspace-compose
YAML
printf '# a comment\n\nhello\n  # an indented comment\n' > "$WS/WORKSPACE.packages"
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
for t in Workspace "Host app" ATOM Companion "Workspace guide" \
  "Release candidate (rc)" "Stable release" Promotion "Testers' OK" "Release evidence"; do
  check "GLOSSARY.md is seeded with the term $t" grep -q "^\*\*$t\*\*" "$WS/GLOSSARY.md"
done

# the umbrella repo with fixture submodules: two host apps (one with a dash)
# and one ATOM
# shellcheck source=test/fixtures/rails-app.sh
. test/fixtures/rails-app.sh
fixture() {
  local dir=$WORK/fixtures/$1
  mkdir -p "$dir" && git -C "$dir" init -q -b release/3
  echo "# $1" > "$dir/README.md"
  printf 'Gemfile.lock\nlog/\ntmp/\n' > "$dir/.gitignore"
  printf 'source "https://rubygems.org"\ngem "rails", "~> 8.1.4"\ngem "pg"\n' > "$dir/Gemfile"
  if [ "$2" = atom ]; then
    mkdir -p "$dir/lib" && touch "$dir/lib/$1.rb"
    printf 'Gem::Specification.new do |s|\n  s.name = "%s"; s.version = "1.0.0"; s.summary = s.name; s.authors = ["t"]; s.files = ["lib/%s.rb"]\nend\n' "$1" "$1" > "$dir/$1.gemspec"
  fi
  if [ "$2" = atom ]; then rails_app "$dir/test/dummy" ../../../Gemfile; else rails_app "$dir" ../Gemfile; fi
  git -C "$dir" add . && git -C "$dir" -c user.name=t -c user.email=t@t commit -qm init
}
G=(git -C "$WS" -c user.name=t -c user.email=t@t -c protocol.file.allow=always)
"${G[@]}" init -q -b release/3
fixture shop-app app; fixture crm app; fixture atom_one atom
"${G[@]}" submodule add -q -b release/3 "$WORK/fixtures/shop-app" apps/shop-app
"${G[@]}" submodule add -q -b release/3 "$WORK/fixtures/crm" apps/crm
"${G[@]}" submodule add -q -b release/3 "$WORK/fixtures/atom_one" atoms/atom_one
"${G[@]}" add -A && "${G[@]}" commit -qm "Workspace"
mkdir -p "$WS/worktrees/shop-app-42" && touch "$WS/worktrees/shop-app-42/file" \
  "$WS/Gemfile.workspace" "$WS/Gemfile.workspace.lock" "$WS/.devcontainer/.env"
check "the umbrella ignores worktrees/, .devcontainer/.env and an alternative Gemfile pair at its root" \
  [ -z "$("${G[@]}" status --porcelain)" ]
rm -f "$WS/Gemfile.workspace" "$WS/Gemfile.workspace.lock" "$WS/.devcontainer/.env"

# ── devcontainer up ───────────────────────────────────────────────────────────
echo "=== devcontainer up ==="
# A throwaway host HOME with logins to mount; ~/.config/glab-cli, ~/.config/git,
# ~/.odooly and ~/.claude.json are missing on purpose (initializeCommand creates them).
mkdir -p "$FAKE_HOME/.claude" "$FAKE_HOME/.config/gh" "$FAKE_HOME/.ssh" "$FAKE_HOME/.docker"
echo marker > "$FAKE_HOME/.config/gh/hosts.yml"
echo marker > "$FAKE_HOME/.ssh/known_hosts"
echo '{}' > "$FAKE_HOME/.docker/config.json"
run_dc() {
  HOME=$FAKE_HOME DOCKER_CONFIG=${DOCKER_CONFIG:-$REAL_HOME/.docker} \
    npm_config_cache=${npm_config_cache:-$REAL_HOME/.npm} THECORE_DEV_IMAGE=$DEV \
    "${DEVCONTAINER[@]}" "$@"
}
# --frozen-lockfile: the template's devcontainer-lock.json covers every feature as resolved
rc=0; run_dc up --frozen-lockfile --workspace-folder "$WS" > "$WORK/up.log" 2>&1 || rc=$?
check "devcontainer up succeeds (rc $rc: $(tail -5 "$WORK/up.log" | tr '\n' ' '))" [ "$rc" -eq 0 ]
if [ "$rc" -ne 0 ]; then finish; exit 1; fi
# Every check below finds the containers by this name: with another one they would all mislead.
project=$("${DOCKER[@]}" ps --filter "label=devcontainer.local_folder=$WS" --format '{{.Label "com.docker.compose.project"}}' 2> /dev/null) || true
check "the containers are in the Workspace's own compose project (wanted $NAME, got '$project': if it is another one, its containers and volume stay, remove them by hand)" \
  [ "$project" = "$NAME" ]
if [ "$project" != "$NAME" ]; then finish; exit 1; fi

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
# several git accounts on one machine (the guide's annexes/github-accounts.md): ~/.gitconfig, which
# VS Code copies into the container, includes a file per account by folder, from ~/.config/git
printf '[user]\n\temail = work@example.com\n' > "$FAKE_HOME/.config/git/work"
git_rc=0; inside 'touch ~/.config/git/x' || git_rc=$?
check "~/.config/git is mounted, read-only, and created on the host when missing" \
  [ "$(inside 'cat ~/.config/git/work')" = "$(cat "$FAKE_HOME/.config/git/work")" -a "$git_rc" -ne 0 ]
got=$(inside "printf '[user]\n\temail = me@example.com\n[includeIf \"gitdir:$WS/\"]\n\tpath = ~/.config/git/work\n' > ~/.gitconfig
  git -C apps/shop-app config user.email; git init -q /tmp/elsewhere; git -C /tmp/elsewhere config user.email; rm ~/.gitconfig" | tr '\n' ' ')
check "an account's git settings, included by folder, hold in a submodule and not elsewhere ($got)" \
  [ "$got" = "work@example.com me@example.com " ]
check "the glab login, ~/.claude, ~/.claude.json and ~/.docker/config.json are mounted" \
  inside 'test -d ~/.config/glab-cli && test -d ~/.claude && test -f ~/.claude.json && test -f ~/.docker/config.json'
# Odooly's odooly.ini holds an API key (#136)
odooly_mode() { stat -c %a "$FAKE_HOME/.odooly" 2> /dev/null || true; }
check "~/.odooly is created on the host when missing, for its user only ($(odooly_mode))" [ "$(odooly_mode)" = 700 ]
echo marker > "$FAKE_HOME/.odooly/odooly.ini" || true
check "the Odooly login is mounted at the same path" [ "$(inside 'cat ~/.odooly/odooly.ini')" = marker ]
chmod 750 "$FAKE_HOME/.odooly" || true
(cd "$WS" && HOME=$FAKE_HOME bash .devcontainer/host-logins.sh)
check "host-logins.sh run again leaves an existing ~/.odooly as it was" \
  [ "$(odooly_mode) $(cat "$FAKE_HOME/.odooly/odooly.ini" 2> /dev/null)" = "750 marker" ]
check "~/.config is the user's (mounts did not make it root's)" inside 'touch ~/.config/x'
check "initializeCommand captured the identity in .devcontainer/.env" \
  grep -qx "HOST_USER=$(id -un)" "$WS/.devcontainer/.env"

# ── features, the system-tests profile, the Workspace's extensions (#84) ──────
echo "=== features and extensions ==="
for t in gh glab odooly claude node npm docker lsof htop strace netstat killall ncdu nano vi less dialog man jq zip ip; do
  check "$t is on PATH" inside "command -v $t > /dev/null"
done
got=$(inside 'odooly --version' || true)
check "odooly runs, at the pinned version ($got)" bash -c '[ -n "$1" ] && [ "$0" = "$1" ]' "$got" "$ODOOLY"
host_daemon=$("${DOCKER[@]}" info --format '{{.ID}}' 2> /dev/null || true)
check "docker talks to the host daemon, without sudo" \
  bash -c '[ -n "$0" ] && [ "$0" = "$1" ]' "$host_daemon" "$(inside "docker info --format '{{.ID}}'")"
check "docker sees the Workspace's own db container" \
  bash -c 'grep -q "$0" <<< "$1"' "$NAME" "$(inside "docker ps --filter label=com.docker.compose.service=db --format '{{.Label \"com.docker.compose.project\"}}'")"
running() { "${DOCKER[@]}" ps --filter "label=com.docker.compose.project=$NAME" --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '; }
check "the system-tests profile is off by default ($(running))" bash -c '[[ " $0" != *" selenium "* && " $0" != *" openldap "* ]]' "$(running)"
app_id() { "${DOCKER[@]}" ps -q --filter "label=com.docker.compose.project=$NAME" --filter label=com.docker.compose.service=app; }
APP_ID=$(app_id)
# on demand, from a Workspace terminal, as docs/agents/devcontainer.md says
rc=0; out=$(inside "docker compose -p $NAME -f .devcontainer/docker-compose.yml -f WORKSPACE.compose.yml --profile system-tests up -d selenium openldap 2>&1") || rc=$?
check "the system-tests profile starts on demand (rc $rc: $(running))" \
  bash -c '[ "$1" -eq 0 ] && [[ " $0" == *" selenium "* && " $0" == *" openldap "* && " $0" == *" app "* ]]' "$(running)" "$rc"
check "app reaches selenium and openldap (also as ldap) by name" \
  inside 'getent hosts selenium > /dev/null && getent hosts openldap > /dev/null && getent hosts ldap > /dev/null && [ "$SELENIUM_URL" = http://selenium:4444 ]'
# the test LDAP server's passwords: random, per checkout, never in a committed file
ldap_as() { # ldap_as <dn> <variable of app holding its password>
  "${DOCKER[@]}" exec "$("${DOCKER[@]}" ps -q --filter "label=com.docker.compose.project=$NAME" --filter label=com.docker.compose.service=openldap)" \
    ldapwhoami -x -H ldap://localhost -D "$1" -w "$(inside "echo \$$2")" 2>&1
}
for _ in $(seq 30); do ldap_as cn=admin,dc=example,dc=com SYSTEM_TESTS_LDAP_ADMIN_PASSWORD | grep -q "^dn:cn=admin" && break; sleep 1; done
got=$(ldap_as cn=admin,dc=example,dc=com SYSTEM_TESTS_LDAP_ADMIN_PASSWORD || true)
check "the LDAP admin logs in with the password app has ($got)" [ "$got" = "dn:cn=admin,dc=example,dc=com" ]
got=$(ldap_as uid=ldap.user,ou=people,dc=example,dc=com SYSTEM_TESTS_LDAP_USER_PASSWORD || true)
check "so does the test user ($got)" [ "$got" = "dn:uid=ldap.user,ou=people,dc=example,dc=com" ]
ldap_passwords() { sed -n 's/^SYSTEM_TESTS_LDAP_[A-Z]*_PASSWORD=//p' "$WS/.devcontainer/.env" | tr '\n' ' '; }
read -r LDAP_ADMIN LDAP_USER <<< "$(ldap_passwords)"
check "both are random, different, in the ignored .env and nowhere else in the Workspace" bash -c '
  [[ $1 =~ ^[0-9a-f]{32}$ && $2 =~ ^[0-9a-f]{32}$ && $1 != "$2" ]] && git -C "$0" check-ignore -q .devcontainer/.env && ! git -C "$0" grep -qE "$1|$2"' "$WS" "$LDAP_ADMIN" "$LDAP_USER"
(cd "$WS" && bash .devcontainer/test-credentials.sh)
check "test-credentials.sh run again keeps them" [ "$(ldap_passwords)" = "$LDAP_ADMIN $LDAP_USER " ]
check "starting the profile left app as it was (same container)" bash -c '[ -n "$0" ] && [ "$0" = "$1" ]' "$APP_ID" "$(app_id)"
check "WORKSPACE.compose.yml's variable reaches app" [ "$(inside 'echo $TW_EXTENSION_VARIABLE')" = from-workspace-compose ]
check "WORKSPACE.packages' package is installed" inside 'dpkg -s hello > /dev/null && command -v hello > /dev/null'

# ── databases ─────────────────────────────────────────────────────────────────
echo "=== Postgres and databases ==="
PG_TAG=$(sed -n 's/^ *image: postgres:\([0-9]*\).*/\1/p' "$WS/.devcontainer/docker-compose.yml")
check "Postgres answers as postgres without a password on the template's major $PG_TAG" \
  bash -c '[ -n "$1" ] && [ "$(cut -d. -f1 <<< "$0")" = "$1" ]' "$(inside 'unset PGPASSWORD; psql -X -tA -d postgres -c "show server_version"')" "$PG_TAG"
check "max_locks_per_transaction is 1024, max_connections 300" \
  [ "$(inside 'psql -X -tA -d postgres -c "show max_locks_per_transaction" -c "show max_connections"' | tr '\n' ' ')" = "1024 300 " ]
check "app has PGHOST/PGUSER and no DATABASE_URL" \
  inside '[ "$PGHOST" = db ] && [ "$PGUSER" = postgres ] && [ -z "${DATABASE_URL+x}" ]'
db_ports=$("${DOCKER[@]}" ps --filter "label=com.docker.compose.project=$NAME" --filter label=com.docker.compose.service=db --format '{{.Ports}}')
check "db runs with no port published on the host ($db_ports)" bash -c '[ -n "$0" ] && [[ "$0" != *"->"* ]]' "$db_ports"

dbs() { inside 'psql -X -tA -d postgres -c "select datname from pg_database order by 1"' | grep -E '_(dev|test)(_[0-9]+)?$' | tr '\n' ' '; }
has_db() { grep -qw -- "$1" <<< " $(dbs) "; }
# Each app's own .bundle/config is Bundler's local config, in scripts and in
# terminals (#88: add-app/add-atom write the path there, #89 the linked Gemfile).
mkdir -p "$WS/apps/crm/.bundle" && printf 'BUNDLE_JOBS: "7"\n' > "$WS/apps/crm/.bundle/config"
check "Bundler reads an app's own .bundle/config in a script" \
  bash -c 'grep -q "local app (.*apps/crm/.bundle/config): 7$" <<< "$0"' "$(inside 'cd apps/crm && bundle config get jobs')"
check "and in an interactive terminal (after the dev image's .bashrc)" \
  bash -c 'grep -q "local app (.*apps/crm/.bundle/config): 7$" <<< "$0"' "$(inside 'cd apps/crm && bash -ic "bundle config get jobs" 2> /dev/null')"
rm -rf "$WS/apps/crm/.bundle"
# the gems: rails from the dev image, pg from rubygems.org; with no path of its
# own a folder uses the image's GEM_HOME, not the dev image's old global path
check "Bundler has no global path: a folder without its own installs in GEM_HOME" \
  [ "$(inside 'cd apps/crm && bundle config get --parseable path; echo $GEM_HOME; test -w $GEM_HOME && echo writable' | tr '\n' ' ')" = "/usr/local/bundle writable " ]
bundle_in() { inside "cd '$1' && bundle install --prefer-local --quiet 2>&1" >> "$WORK/bundle.log" 2>&1; }
rc=0; for d in apps/shop-app apps/crm atoms/atom_one; do bundle_in "$d" || rc=$?; done
check "the fixture apps' bundles install (rc $rc)" [ "$rc" -eq 0 ]

# the alternative Gemfile pair where link really writes it, inside an app, whose
# git the umbrella's .gitignore does not reach
rc=0; out=$(inside 'thecore-workspace link atom_one --app shop-app 2>&1') || rc=$?
check "link writes apps/shop-app/Gemfile.workspace and its lock (rc $rc: $(tail -3 <<< "$out" | tr '\n' ' '))" \
  bash -c '[ "$0" -eq 0 ] && [ -f "$1/Gemfile.workspace" ] && [ -f "$1/Gemfile.workspace.lock" ]' "$rc" "$WS/apps/shop-app"
check "git sees neither, in the app or in the umbrella" \
  [ -z "$(git -C "$WS/apps/shop-app" status --porcelain)$("${G[@]}" status --porcelain --ignore-submodules=none -- apps/shop-app)" ]
inside 'thecore-workspace unlink atom_one' > /dev/null || true

# the tests' logs, where the container sees them (worktrees/ is ignored)
LOGS=$WS/worktrees/.logs; mkdir -p "$LOGS"
for f in apps/shop-app:shop_app apps/crm:crm; do
  dir=${f%%:*} base=${f##*:}
  rc=0; inside "cd $dir && thecore-workspace-db.sh create" > /dev/null || rc=$?
  check "db create in $dir creates ${base}_dev and ${base}_test (rc $rc)" bash -c 'has() { grep -qw -- "$1" <<< " $0 "; }; has "$1_dev" && has "$1_test"' "$(dbs)" "$base"
  check "$dir names its development database ${base}_dev" \
    [ "$(inside "cd $dir && bin/rails runner -e development 'puts ActiveRecord::Base.connection_db_config.database'")" = "${base}_dev" ]
  inside "psql -X -q -d ${base}_dev -c 'create table keep_me (x int); insert into keep_me values (1)'" > /dev/null || true
  log=$LOGS/$base-tests.log; : > "$log"
  rc=0; inside "cd $dir && DB_LOG=$log bin/rails test 2>&1" > "$WORK/$base-run.log" 2>&1 || rc=$?
  check "$dir's tests pass (rc $rc: $(tail -3 "$WORK/$base-run.log" | tr '\n' ' '))" [ "$rc" -eq 0 ]
  check "$dir's tests ran on ${base}_test only ($(sort -u "$log" | tr '\n' ' '))" [ "$(sort -u "$log")" = "${base}_test" ]
  : > "$log"
  rc=0; inside "cd $dir && PARALLEL=1 DB_LOG=$log bin/rails test 2>&1" > "$WORK/$base-run.log" 2>&1 || rc=$?
  check "$dir's parallel tests run on Rails' suffixed names ($(sort -u "$log" | tr '\n' ' '))" \
    bash -c '[ "$1" -eq 0 ] && [ -s "$0" ] && ! grep -vqE "^$2_test_[0-9]+$" "$0"' "$log" "$rc" "$base"
  check "the tests never touched ${base}_dev" [ "$(inside "psql -X -tA -d ${base}_dev -c 'select x from keep_me'")" = 1 ]
done

rc=0; inside "cd apps/shop-app && thecore-workspace-db.sh reset" > /dev/null || rc=$?
check "db reset recreates shop_app's databases empty, parallel copies gone (rc $rc)" \
  bash -c '[ "$0" -eq 0 ] && [ -z "$1" ] && [[ "$2" != *shop_app_test_* ]] && [[ "$2" == *" shop_app_dev "* ]]' \
  "$rc" "$(inside "psql -X -tA -d shop_app_dev -c \"select 1 from pg_tables where tablename = 'keep_me'\"")" " $(dbs) "
rc=0; inside "cd apps/crm && thecore-workspace-db.sh drop" > /dev/null || rc=$?
check "db drop removes crm_dev, crm_test and its parallel copies (rc $rc)" bash -c '[ "$0" -eq 0 ] && [[ "$1" != *" crm_"* ]]' "$rc" " $(dbs) "

rc=0; inside "cd atoms/atom_one/test/dummy && thecore-workspace-db.sh create" > /dev/null || rc=$?
check "db create in the ATOM's dummy app creates atom_one_test (rc $rc)" has_db atom_one_test
check "the ATOM's dummy app tests on atom_one_test" \
  [ "$(inside "cd atoms/atom_one/test/dummy && bin/rails runner -e test 'puts ActiveRecord::Base.connection_db_config.database'")" = atom_one_test ]
rc=0; inside "cd atoms/atom_one/test/dummy && DB_LOG=$LOGS/atom-tests.log bin/rails test 2>&1" > "$WORK/atom-run.log" 2>&1 || rc=$?
check "the ATOM's tests run on atom_one_test (rc $rc)" bash -c '[ "$0" -eq 0 ] && [ "$(sort -u "$1")" = atom_one_test ]' "$rc" "$LOGS/atom-tests.log"

# (worktrees/shop-app-42 is the ignored folder of the git status check above)
rc=0; inside 'git -C apps/shop-app worktree add -q ../../worktrees/shop-app-7 -b ticket-7' > /dev/null 2>&1 || rc=$?
bundle_in worktrees/shop-app-7 || rc=$?
inside 'cd worktrees/shop-app-7 && thecore-workspace-db.sh create' > /dev/null || rc=$?
check "a worktree of shop-app gets its own shop_app_7_dev/_test (rc $rc)" bash -c 'has() { grep -qw -- "$1" <<< " $0 "; }; [ "$1" -eq 0 ] && has shop_app_7_dev && has shop_app_7_test' "$(dbs)" "$rc"
check "the worktree's app tests on shop_app_7_test" \
  [ "$(inside "cd worktrees/shop-app-7 && bin/rails runner -e test 'puts ActiveRecord::Base.connection_db_config.database'")" = shop_app_7_test ]
inside 'git -C apps/shop-app worktree remove --force ../../worktrees/shop-app-7' > /dev/null 2>&1 || true
check "the worktree is removed" [ ! -e "$WS/worktrees/shop-app-7" ]
rc=0; out=$(inside 'thecore-workspace-db.sh prune') || rc=$?
check "prune drops the removed worktree's databases and keeps the others (rc $rc: $out)" \
  bash -c '[ "$0" -eq 0 ] && [[ "$1" != *shop_app_7_* ]] && [[ "$1" == *" shop_app_dev "* ]] && [[ "$1" == *" atom_one_test "* ]]' "$rc" " $(dbs) "
rc=0; inside 'thecore-workspace-db.sh create' > /dev/null 2>&1 || rc=$?
check "db create at the umbrella root (not an app, an ATOM or a worktree) is refused (rc $rc)" [ "$rc" -ne 0 ]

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
