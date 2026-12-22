#!/bin/bash
# Test suite for the ownership self-heal Dockerfile.dev writes into ~/.bashrc
# Usage: bash test/bashrc-chown.sh   (DOCKERFILE=<path> to check another copy)
# No docker daemon needed: runs the .bashrc chown lines with fake `sudo` and `stat`
# on PATH.
#
# Why: .bashrc runs on every interactive shell, including the one VS Code's
# userEnvProbe (loginInteractiveShell) starts and times out after ~10s. An
# unconditional `sudo chown -R` of the app folder walked every file of the
# workspace (1.8M with vendor/ working clones: 11s), so the devcontainer
# failed to open with "Unable to resolve your shell environment". The chown
# must only run when the folder is not already owned by vscode.

set -euo pipefail
cd "$(dirname "$0")/.."

DOCKERFILE="${DOCKERFILE:-Dockerfile.dev}"
PASS=0; FAIL=0

ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# The .bashrc lines Dockerfile.dev echoes that mention chown, unquoted from the
# `echo '...' >> ~/.bashrc` form.
grep -o "echo '[^']*chown[^']*' >> ~/.bashrc" "$DOCKERFILE" \
  | sed -e "s/^echo '//" -e "s/' >> ~\/.bashrc\$//" > "$WORK/chown-lines.sh"

echo "bashrc chown lines in $DOCKERFILE:"
[ -s "$WORK/chown-lines.sh" ] && ok "found $(wc -l < "$WORK/chown-lines.sh") line(s)" \
  || fail "no chown line found (the extraction pattern no longer matches)"

# Fake sudo records its arguments; fake stat prints $FAKE_OWNER as the owner.
mkdir -p "$WORK/bin" "$WORK/home" "$WORK/app"
cat > "$WORK/bin/sudo" <<'EOF'
#!/bin/bash
echo "$*" >> "$SUDO_LOG"
EOF
cat > "$WORK/bin/stat" <<'EOF'
#!/bin/bash
echo "$FAKE_OWNER"
EOF
chmod +x "$WORK/bin/sudo" "$WORK/bin/stat"

# $1: owner the fake stat reports. Prints the sudo calls the lines made.
run_lines() {
  : > "$WORK/sudo.log"
  HOME="$WORK/home" THECORE_APP_DIR="$WORK/app" PATH="$WORK/bin:$PATH" \
    SUDO_LOG="$WORK/sudo.log" FAKE_OWNER="$1" bash "$WORK/chown-lines.sh"
  cat "$WORK/sudo.log"
}

calls=$(run_lines vscode)
[ -z "$calls" ] && ok "no chown when home and app are already owned by vscode" \
  || fail "chown runs although vscode already owns them: $calls"

calls=$(run_lines root)
grep -q "chown -R vscode:vscode $WORK/home\$" <<< "$calls" \
  && ok "home is chowned when not owned by vscode" \
  || fail "home not chowned when owned by root — got: '$calls'"
grep -q "chown -R vscode:vscode $WORK/app\$" <<< "$calls" \
  && ok "app folder is chowned when not owned by vscode" \
  || fail "app folder not chowned when owned by root — got: '$calls'"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
