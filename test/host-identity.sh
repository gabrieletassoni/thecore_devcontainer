#!/bin/bash
# Test suite for the host identity (#80, spec #74): the host-side capture
# .devcontainer/host-identity.sh and the rename script scripts/thecore-host-user.sh
# the dev image ships at /usr/bin.
# Usage: bash test/host-identity.sh
#   DEV_IMAGE=<tag>  use an already built dev image instead of building Dockerfile.dev
#   DOCKER="sudo docker" or a plain daemon; without one the image part is skipped.
# The capture part needs no daemon. The image part builds the dev image locally
# (Dockerfile.dev on the published thecore-common, ~5 min), then derived images
# from test/fixtures/host-identity/Dockerfile (the recipe the Workspace template
# uses) with: the running host's identity, a macOS-like one (501/20,
# /Users/<name>), empty values and a uid already taken.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else fail "$desc"; fi; }

WORK=$(mktemp -d)
TAGS=()
cleanup() {
  for t in "${TAGS[@]}"; do "${DOCKER[@]}" rmi -f "$t" > /dev/null 2>&1 || true; done
  rm -rf "$WORK" 2> /dev/null || true
}
trap cleanup EXIT

# ── host-side capture ─────────────────────────────────────────────────────────
echo "=== .devcontainer/host-identity.sh ==="
mkdir -p "$WORK/cap/.devcontainer" "$WORK/fakebin"
cp .devcontainer/host-identity.sh "$WORK/cap/.devcontainer/"
CAP="$WORK/cap/.devcontainer/host-identity.sh"
ENV_FILE="$WORK/cap/.devcontainer/.env"

want="HOST_USER=$(id -un)
HOST_UID=$(id -u)
HOST_GID=$(id -g)
HOST_HOME=$HOME"
host_lines() { grep -E '^HOST_(USER|UID|GID|HOME)=' "$ENV_FILE" 2> /dev/null || true; }

rc=0; bash "$CAP" > /dev/null 2>&1 || rc=$?
check "writes HOST_USER, HOST_UID, HOST_GID and HOST_HOME of the running user (rc $rc)" \
  [ "$rc" -eq 0 -a "$(host_lines)" = "$want" ]

printf 'DOCKER_SOCKET_GID=973\nHOST_UID=1\n# a comment\nOTHER=x\n' > "$ENV_FILE"
bash "$CAP" > /dev/null 2>&1 || true
check "keeps every other line" \
  [ "$(grep -vE '^HOST_(USER|UID|GID|HOME)=' "$ENV_FILE")" = "DOCKER_SOCKET_GID=973
# a comment
OTHER=x" ]
check "rewrites the keys already there, once each" [ "$(host_lines)" = "$want" ]

before=$(cat "$ENV_FILE"); bash "$CAP" > /dev/null 2>&1 || true
check "is idempotent" [ "$(cat "$ENV_FILE")" = "$before" ]

# A Windows host (Git Bash / MSYS from a Windows path) has no usable identity.
printf '#!/bin/sh\necho MINGW64_NT-10.0\n' > "$WORK/fakebin/uname"; chmod +x "$WORK/fakebin/uname"
printf 'OTHER=x\n' > "$ENV_FILE"
rc=0; out=$(PATH="$WORK/fakebin:$PATH" bash "$CAP" 2>&1) || rc=$?
check "on Windows writes the four keys empty (rc $rc)" [ "$rc" -eq 0 -a "$(host_lines)" = "HOST_USER=
HOST_UID=
HOST_GID=
HOST_HOME=" ]
check "on Windows warns that the container falls back to vscode (got: $out)" grep -qi "warning.*vscode" <<< "$out"
check "on Windows keeps other lines" grep -qx "OTHER=x" "$ENV_FILE"

# `id` failing: no identity either, and still exit 0
rm -f "$WORK/fakebin/uname"
printf '#!/bin/sh\nexit 1\n' > "$WORK/fakebin/id"; chmod +x "$WORK/fakebin/id"
rc=0; out=$(PATH="$WORK/fakebin:$PATH" bash "$CAP" 2>&1) || rc=$?
check "without an identity writes empty values with a warning and exits 0 (rc $rc)" \
  [ "$rc" -eq 0 -a "$(host_lines | tr '\n' ' ')" = "HOST_USER= HOST_UID= HOST_GID= HOST_HOME= " ]
rm -f "$WORK/fakebin/id"

# An unwritable .devcontainer never fails initializeCommand
chmod 500 "$WORK/cap/.devcontainer"; rm -f "$ENV_FILE" 2> /dev/null || true
rc=0; bash "$CAP" > /dev/null 2>&1 || rc=$?
chmod 700 "$WORK/cap/.devcontainer"
check "exits 0 even when .env cannot be written (rc $rc)" [ "$rc" -eq 0 ]

check ".devcontainer/.env is gitignored (it is per host)" git check-ignore -q .devcontainer/.env

# ── .bashrc ───────────────────────────────────────────────────────────────────
echo "=== Dockerfile.dev's .bashrc ==="
bashrc_lines=$(grep -E ">> ~/\.bashrc" Dockerfile.dev || true)
check ".bashrc has no chown" bash -c '! grep -q chown <<< "$1"' _ "$bashrc_lines"
# the user name, not VS Code's own ~/.vscode-server
check ".bashrc names no vscode user" bash -c '! grep -qP "(?<![.\\w-])vscode(?![\\w-])" <<< "$1"' _ "$bashrc_lines"
check "the chown self-heal test is gone with it" [ ! -e test/bashrc-chown.sh ]

# ── images ────────────────────────────────────────────────────────────────────
echo "=== rename in derived images (real docker) ==="
if [ -n "${DOCKER:-}" ]; then read -r -a DOCKER <<< "$DOCKER"
elif docker info > /dev/null 2>&1; then DOCKER=(docker)
elif sudo -n docker info > /dev/null 2>&1; then DOCKER=(sudo -n docker)
else DOCKER=(); fi
if [ "${#DOCKER[@]}" -eq 0 ] || ! "${DOCKER[@]}" info > /dev/null 2>&1; then
  echo "  SKIP: no docker daemon"
  echo; echo "$PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]; exit
fi

if [ -n "${DEV_IMAGE:-}" ]; then
  DEV=$DEV_IMAGE
else
  DEV=thecore-test/identity-dev:$$; TAGS+=("$DEV")
  # Dockerfile.dev's context: the repo, without the submodule.
  CTX=$WORK/ctx; mkdir -p "$CTX"
  git ls-files -z --cached --others --exclude-standard | grep -zv '^submodules/' | xargs -0 cp --parents -t "$CTX"
  mkdir -p "$CTX/build"
  # a thecore_generators version not on rubygems.org yet: the gem bin/thecore-generators-gem built
  cp build/thecore_generators-*.gem "$CTX/build/" 2> /dev/null || true
  echo "  building the dev image (Dockerfile.dev)..."
  if ! DOCKER_BUILDKIT=1 "${DOCKER[@]}" build -q -f "$CTX/Dockerfile.dev" -t "$DEV" "$CTX" > "$WORK/dev-build.log" 2>&1; then
    fail "the dev image builds: $(tail -20 "$WORK/dev-build.log")"
    echo; echo "$PASS passed, $FAIL failed"; exit 1
  fi
fi

check "the published dev image still runs as vscode (CI jobs)" \
  [ "$("${DOCKER[@]}" run --rm "$DEV" whoami 2> /dev/null)" = vscode ]

# $1 tag, then user uid gid home. Prints the build log to $WORK/<tag>.log.
build_derived() {
  local tag=$1; TAGS+=("$tag")
  DOCKER_BUILDKIT=1 "${DOCKER[@]}" build --progress=plain --no-cache \
    --build-arg "DEV_IMAGE=$DEV" --build-arg "HOST_USER=$2" --build-arg "HOST_UID=$3" \
    --build-arg "HOST_GID=$4" --build-arg "HOST_HOME=$5" \
    -t "$tag" "$REPO/test/fixtures/host-identity" > "$WORK/build.log" 2>&1
}

# $1 label, $2 tag, then the expected user uid gid home. The Workspace is
# bind-mounted at the same absolute path inside and out.
check_container() {
  local label=$1 tag=$2 user=$3 uid=$4 gid=$5 home=$6
  local ws="$WORK/ws-$label"; mkdir -p "$ws"
  [ "$uid" = "$(id -u)" ] || chmod 777 "$ws"
  local run=("${DOCKER[@]}" run --rm -v "$ws:$ws" -w "$ws" "$tag")
  local got
  got=$("${run[@]}" bash -c 'echo "$(whoami) $(id -u) $(id -g) $HOME"' 2>&1 || true)
  check "$label: whoami, id -u, id -g, \$HOME = $user $uid $gid $home (got: $got)" \
    [ "$got" = "$user $uid $gid $home" ]
  "${run[@]}" touch "$ws/created" > /dev/null 2>&1 || true
  got=$(stat -c '%u' "$ws/created" 2> /dev/null || echo none)
  check "$label: a file created in the bind mount is owned on the host by $uid (got: $got)" [ "$got" = "$uid" ]
  got=$("${DOCKER[@]}" run --rm -t -v "$ws:$ws" -w "$ws" "$tag" bash -i -x -c 'echo SHELL-OK' 2>&1 | tr -d '\r' || true)
  check "$label: bash -i starts" grep -qx "SHELL-OK" <<< "$got"
  check "$label: bash -i runs no chown" bash -c '! grep -E "^\++ .*chown" <<< "$1"' _ "$got"
  local errs; errs=$(grep -v '^+' <<< "$got" | grep -iE 'error|no such file|permission denied|not found|cannot' || true)
  check "$label: bash -i prints no error (got: $errs)" [ -z "$errs" ]
  check "$label: passwordless sudo" "${run[@]}" sudo -n true
  got=$("${run[@]}" id -nG 2> /dev/null || true)
  check "$label: in the docker group (groups: $got)" grep -qw docker <<< "$got"
  rm -f "$ws/created"
}

me=$(id -un)
if build_derived thecore-test/identity-host:$$ "$me" "$(id -u)" "$(id -g)" "/home/$me"; then
  ok "host identity: the derived image builds"
  check_container host thecore-test/identity-host:$$ "$me" "$(id -u)" "$(id -g)" "/home/$me"
  rc=0; "${DOCKER[@]}" run --rm thecore-test/identity-host:$$ \
    sudo thecore-host-user.sh "$me" "$(id -u)" "$(id -g)" "/home/$me" > /dev/null 2>&1 || rc=$?
  check "host identity: the rename run again is a no-op that succeeds (rc $rc)" [ "$rc" -eq 0 ]
else fail "host identity: the derived image builds: $(tail -15 "$WORK/build.log")"; fi

if build_derived thecore-test/identity-mac:$$ jappleseed 501 20 /Users/jappleseed; then
  ok "macOS-like identity: the derived image builds (gid 20 is taken in Debian)"
  check_container mac thecore-test/identity-mac:$$ jappleseed 501 20 /Users/jappleseed
  # run again in one container: the same gid, then a free one, the group of the image left alone
  rc=0; got=$("${DOCKER[@]}" run --rm thecore-test/identity-mac:$$ bash -c '
    again() { sudo thecore-host-user.sh jappleseed 501 "$1" /Users/jappleseed > /dev/null && echo "$(id -g jappleseed) $(getent group 20 | cut -d: -f1)"; }
    before=$(getent group 20); again 20 && [ "$(getent group 20)" = "$before" ] && again 4242' 2>&1 | tr '\n' ';') || rc=$?
  check "macOS-like identity: the rename run again never touches the image's group with gid 20 (rc $rc, got: $got)" \
    [ "$got" = "20 dialout;4242 dialout;" ]
else fail "macOS-like identity: the derived image builds: $(tail -15 "$WORK/build.log")"; fi

if build_derived thecore-test/identity-empty:$$ "" "" "" ""; then
  ok "empty values: the derived image builds"
  check "empty values: the build warns that the user stays vscode" grep -qi "warning.*vscode" "$WORK/build.log"
  vuid=$("${DOCKER[@]}" run --rm "$DEV" id -u); vgid=$("${DOCKER[@]}" run --rm "$DEV" id -g)
  check_container empty thecore-test/identity-empty:$$ vscode "$vuid" "$vgid" /home/vscode
else fail "empty values: the derived image builds: $(tail -15 "$WORK/build.log")"; fi

# uid 33 is www-data in Debian
if build_derived thecore-test/identity-clash:$$ clashuser 33 1000 /home/clashuser; then
  fail "a uid already taken fails the build"
else
  ok "a uid already taken fails the build"
  check "the failure names both users (www-data and clashuser)" \
    bash -c 'grep -q "www-data" "$1" && grep -q "clashuser" "$1"' _ "$WORK/build.log"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
