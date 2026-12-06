#!/bin/bash
# Test suite for scripts/labs-admin-credentials.sh (docs/adr/0010-labs-admin-passwords-in-gitlab-variables.md)
# Usage: bash test/labs-admin-credentials.sh
# Needs nothing but bash: a fake `curl` stands in for the GitLab API and a fake `ssh` for the Labs host.

set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT="$PWD/scripts/labs-admin-credentials.sh"

PASS=0; FAIL=0

ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

assert_eq() {
  if [[ "$1" == "$2" ]]; then ok "$3"; else fail "$3 — expected '$2', got '$1'"; fi
}

assert_contains() {
  if [[ "$1" == *"$2"* ]]; then ok "$3"; else fail "$3 — expected to find: $2"; fi
}

assert_not_contains() {
  if [[ "$1" != *"$2"* ]]; then ok "$3"; else fail "$3 — expected not to find: $2"; fi
}

MOCK_DIR=$(mktemp -d)
trap 'rm -rf "$MOCK_DIR"' EXIT
mkdir -p "$MOCK_DIR/bin"

# Fake curl: logs its arguments and its stdin, answers with FAKE_<METHOD>_STATUS as the HTTP code
# (the script always asks for `-w %{http_code}`). A header passed as @file is logged with its content.
cat > "$MOCK_DIR/bin/curl" <<'SH'
#!/bin/bash
method=GET; args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -X|--request) method="$2"; args+=("$1" "$2"); shift 2 ;;
    -H|--header)
      if [[ "$2" == @* ]]; then echo "HEADER_FILE_CONTENT $(cat "${2#@}")" >> "$FAKE_LOG/curl.headers"; fi
      args+=("$1" "$2"); shift 2 ;;
    --data-urlencode)
      if [[ "$2" == *@- ]]; then echo "${2%@-}=$(cat)" >> "$FAKE_LOG/curl.stdin"; fi
      args+=("$1" "$2"); shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
echo "$method ${args[*]}" >> "$FAKE_LOG/curl.log"
status_var="FAKE_${method}_STATUS"
printf '%s' "${!status_var:-200}"
[[ "${!status_var:-200}" != "000" ]] || exit 7
SH

# Fake ssh: logs the remote command and its stdin; answers the health check, the admin lookup
# and the password change as the FAKE_* variables say.
cat > "$MOCK_DIR/bin/ssh" <<'SH'
#!/bin/bash
cmd="${*: -1}"
echo "$*" >> "$FAKE_LOG/ssh.log"
case "$cmd" in
  *Health.Status*) echo "${FAKE_HEALTH:-healthy}" ;;
  *ADMIN_EMAIL*)
    if [[ -n "${FAKE_LOOKUP_FAIL:-}" ]]; then echo "Error response from daemon: No such container" >&2; exit 1; fi
    [[ -n "${FAKE_ADMIN_EMAIL:-}" ]] && echo "ADMIN_EMAIL=$FAKE_ADMIN_EMAIL"; exit 0 ;;
  *password_confirmation*) echo "SET $(cat)" >> "$FAKE_LOG/ssh.stdin"
    echo 'DEBUG User Update SET "encrypted_password" = $2a$12$hash'
    [[ "${FAKE_SET_STATUS:-0}" == 0 ]] || echo "ActiveRecord::RecordInvalid: boom" >&2
    exit "${FAKE_SET_STATUS:-0}" ;;
esac
SH
chmod +x "$MOCK_DIR/bin/curl" "$MOCK_DIR/bin/ssh"
export PATH="$MOCK_DIR/bin:$PATH"

case_n=0
# new_case: a fresh log directory, a customer env file and the CI environment of a Labs deploy
new_case() {
  case_n=$((case_n + 1))
  export FAKE_LOG="$MOCK_DIR/log$case_n"
  mkdir -p "$FAKE_LOG"
  : > "$FAKE_LOG/curl.log"; : > "$FAKE_LOG/ssh.log"; : > "$FAKE_LOG/ssh.stdin"
  : > "$FAKE_LOG/curl.stdin"; : > "$FAKE_LOG/curl.headers"
  ENV_FILE="$MOCK_DIR/customer$case_n.env"
  printf '%s\n' "COMPOSE_PROJECT_NAME=mytask3dev-imas" "BE_SUBDOMAIN=mytask3dev-imas-be" \
    "BASE_DOMAIN=labs.bancolini.com" > "$ENV_FILE"
  export LABS_CREDENTIALS_TOKEN=glgat-secret-token
  export CI_SERVER_URL=https://gitlab.example.com
  export DOCKER_HOST_DOMAIN=labs.example.com DOCKER_HOST_PORT=22
  export LABS_ADMIN_WAIT_SECONDS=1 LABS_ADMIN_POLL_SECONDS=0.2
  export FAKE_ADMIN_EMAIL=admin@example.com
  unset FAKE_GET_STATUS FAKE_POST_STATUS FAKE_DELETE_STATUS FAKE_SET_STATUS FAKE_HEALTH FAKE_LOOKUP_FAIL
}

run() { rc=0; OUT=$(bash "$SCRIPT" "$ENV_FILE" 2>&1) || rc=$?; }

echo "a variable already in GitLab leaves the installation alone"
new_case
export FAKE_GET_STATUS=200
run
assert_eq "$rc" "0" "exits 0"
assert_contains "$(cat "$FAKE_LOG/curl.log")" \
  "GET" "asks GitLab for the variable"
assert_contains "$(cat "$FAKE_LOG/curl.log")" \
  "https://gitlab.example.com/api/v4/groups/installations%2Flabs/variables/LABS_ADMIN_PASSWORD_MYTASK3DEV_IMAS" \
  "in installations/labs, named after COMPOSE_PROJECT_NAME"
assert_eq "$(grep -c -v '^GET' "$FAKE_LOG/curl.log" || true)" "0" "writes nothing to GitLab"
assert_eq "$(wc -l < "$FAKE_LOG/ssh.log")" "0" "never reaches the Labs host"

echo "a missing variable: a new password goes to GitLab, then to the lowest-id admin"
new_case
export FAKE_GET_STATUS=404 FAKE_POST_STATUS=201
run
assert_eq "$rc" "0" "exits 0"
curl_log=$(cat "$FAKE_LOG/curl.log")
posted=$(sed -n 's/^value=//p' "$FAKE_LOG/curl.stdin")
set_pw=$(sed -n 's/^SET //p' "$FAKE_LOG/ssh.stdin")
assert_eq "$(grep -n '' "$FAKE_LOG/curl.log" | grep -m1 'POST' | cut -d: -f1)" "2" "the variable is created right after the lookup"
assert_contains "$curl_log" "POST" "creates the variable"
assert_contains "$curl_log" "key=LABS_ADMIN_PASSWORD_MYTASK3DEV_IMAS" "with the installation's key"
assert_contains "$curl_log" "masked=true" "masked"
assert_contains "$curl_log" "protected=false" "not protected"
assert_contains "$curl_log" "raw=true" "never expanded"
assert_contains "$curl_log" "https://mytask3dev-imas-be.labs.bancolini.com" "the description names the backend URL"
assert_contains "$curl_log" "admin@example.com" "and the admin's email"
assert_eq "${#posted}" "32" "the password is 32 characters long"
if [[ "$posted" =~ ^[A-Za-z0-9._-]+$ ]]; then ok "only characters GitLab can mask"; else fail "only characters GitLab can mask — got $posted"; fi
if [[ "$posted" =~ [A-Z] && "$posted" =~ [a-z] && "$posted" =~ [0-9] && "$posted" =~ [._-] ]]; then
  ok "upper, lower, digit and symbol, as the User model requires"
else
  fail "upper, lower, digit and symbol, as the User model requires — got $posted"
fi
assert_eq "$set_pw" "$posted" "the admin gets the same password GitLab holds"
ssh_log=$(cat "$FAKE_LOG/ssh.log")
assert_contains "$ssh_log" "mytask3dev-imas-backend-1" "on the installation's backend container"
assert_contains "$ssh_log" "order(:id)" "the lowest-id admin"
assert_not_contains "$curl_log$ssh_log$OUT" "$posted" "the password is never an argument nor in the output"
assert_not_contains "$curl_log$ssh_log$OUT" "glgat-secret-token" "the token is never an argument nor in the output"
assert_contains "$(cat "$FAKE_LOG/curl.headers")" "PRIVATE-TOKEN: glgat-secret-token" "the token travels as a header"
assert_not_contains "$OUT" "encrypted_password" "the Rails log of the change never reaches the job log"

echo "a new installation: waits until its backend is healthy"
new_case
export FAKE_GET_STATUS=404 FAKE_HEALTH=starting
run
assert_eq "$rc" "1" "gives up after LABS_ADMIN_WAIT_SECONDS"
assert_contains "$OUT" "not healthy" "says why"
assert_eq "$(grep -c POST "$FAKE_LOG/curl.log" || true)" "0" "writes nothing to GitLab"

echo "no admin on the database: fails, writes nothing"
new_case
export FAKE_GET_STATUS=404 FAKE_ADMIN_EMAIL=
run
assert_eq "$rc" "1" "exits non-zero"
assert_contains "$OUT" "no admin" "says why"
assert_eq "$(grep -c POST "$FAKE_LOG/curl.log" || true)" "0" "writes nothing to GitLab"

echo "setting the password fails: the variable is deleted again"
new_case
export FAKE_GET_STATUS=404 FAKE_POST_STATUS=201 FAKE_DELETE_STATUS=204 FAKE_SET_STATUS=1
run
assert_eq "$rc" "1" "exits non-zero"
assert_contains "$(tail -1 "$FAKE_LOG/curl.log")" \
  "DELETE" "deletes the variable it created"
assert_contains "$(tail -1 "$FAKE_LOG/curl.log")" \
  "/variables/LABS_ADMIN_PASSWORD_MYTASK3DEV_IMAS" "that very one"
assert_contains "$OUT" "deleted" "says so"
assert_contains "$OUT" "ActiveRecord::RecordInvalid: boom" "with the error's last line"
assert_not_contains "$OUT" "encrypted_password" "but not the Rails log"

echo "GitLab refuses the variable: the admin keeps its password"
new_case
export FAKE_GET_STATUS=404 FAKE_POST_STATUS=400
run
assert_eq "$rc" "1" "exits non-zero"
assert_eq "$(wc -c < "$FAKE_LOG/ssh.stdin")" "0" "no password reaches the host"

echo "no token: the deploy fails before touching anything"
new_case
unset LABS_CREDENTIALS_TOKEN
run
assert_eq "$rc" "1" "exits non-zero"
assert_contains "$OUT" "LABS_CREDENTIALS_TOKEN" "names the missing variable"
assert_eq "$(wc -l < "$FAKE_LOG/curl.log")" "0" "never calls GitLab"
assert_eq "$(wc -l < "$FAKE_LOG/ssh.log")" "0" "never reaches the Labs host"

echo "GitLab unreachable or failing: the deploy fails and says so"
for get_status in 500 000; do
  new_case
  export FAKE_GET_STATUS=$get_status
  run
  assert_eq "$rc" "1" "GET answering $get_status exits non-zero"
  assert_contains "$OUT" "GitLab answered $get_status" "and names the answer"
  assert_eq "$(wc -l < "$FAKE_LOG/ssh.log")" "0" "never reaches the Labs host"
done

echo "the rollback still reports when GitLab is unreachable"
new_case
export FAKE_GET_STATUS=404 FAKE_POST_STATUS=201 FAKE_DELETE_STATUS=000 FAKE_SET_STATUS=1
run
assert_eq "$rc" "1" "exits non-zero"
assert_contains "$OUT" "GitLab answered 000" "says the delete did not reach GitLab"
assert_contains "$OUT" "ActiveRecord::RecordInvalid: boom" "and why the password was not set"

echo "the admin lookup fails: the error is reported, not 'no admin'"
new_case
export FAKE_GET_STATUS=404 FAKE_LOOKUP_FAIL=1
run
assert_eq "$rc" "1" "exits non-zero"
assert_contains "$OUT" "No such container" "shows the runner's error"
assert_not_contains "$OUT" "no admin" "is not mistaken for an empty database"
assert_eq "$(grep -c POST "$FAKE_LOG/curl.log" || true)" "0" "writes nothing to GitLab"

echo "a backend without a healthcheck: fails at once"
new_case
export FAKE_GET_STATUS=404 FAKE_HEALTH=none LABS_ADMIN_WAIT_SECONDS=30
start=$SECONDS
run
assert_eq "$rc" "1" "exits non-zero"
assert_contains "$OUT" "no healthcheck" "says why"
if (( SECONDS - start < 5 )); then ok "without waiting"; else fail "without waiting"; fi

echo "an env file without the names the key and URL need: fails before touching anything"
for missing in COMPOSE_PROJECT_NAME BE_SUBDOMAIN BASE_DOMAIN; do
  new_case
  sed -i "/^$missing=/d" "$ENV_FILE"
  run
  assert_eq "$rc" "1" "no $missing exits non-zero"
  assert_contains "$OUT" "$missing" "and names it"
  assert_eq "$(wc -l < "$FAKE_LOG/curl.log")" "0" "never calls GitLab"
done

echo "docker-deploy.sh: runs it after compose up for each customer, on Labs only"
DEPLOY_DIR="$MOCK_DIR/app"
mkdir -p "$DEPLOY_DIR/vendor/deploytargets/abslabs_dev" "$DEPLOY_DIR/vendor/deploytargets/customer"
echo "1.2.3" > "$DEPLOY_DIR/version"
echo "ssh://labs.example.com:22" > "$DEPLOY_DIR/vendor/deploytargets/abslabs_dev/docker_dev_host"
echo "ssh://customer.example.com:22" > "$DEPLOY_DIR/vendor/deploytargets/customer/docker_host"
echo "COMPOSE_PROJECT_NAME=one" > "$DEPLOY_DIR/vendor/deploytargets/abslabs_dev/one.env"
echo "COMPOSE_PROJECT_NAME=two" > "$DEPLOY_DIR/vendor/deploytargets/abslabs_dev/two.env"
echo "COMPOSE_PROJECT_NAME=prod" > "$DEPLOY_DIR/vendor/deploytargets/customer/prod.env"
deploy() { (cd "$DEPLOY_DIR" && DRY_RUN=1 CI_REGISTRY_IMAGE=registry/app bash "$OLDPWD/scripts/docker-deploy.sh" 2>&1); }
dev_out=$(TARGETENV=dev LABS_CREDENTIALS_TOKEN=t deploy || true)
assert_contains "$dev_out" "[DRY-RUN] labs-admin-credentials.sh abslabs_dev/one.env" "the first Labs customer"
assert_contains "$dev_out" "[DRY-RUN] labs-admin-credentials.sh abslabs_dev/two.env" "the second Labs customer"
up_line=$(grep -n -m1 "env-file abslabs_dev/one.env up" <<< "$dev_out" | cut -d: -f1 || true)
step_line=$(grep -n -m1 "labs-admin-credentials.sh abslabs_dev/one.env" <<< "$dev_out" | cut -d: -f1 || true)
if [[ -n "$up_line" && -n "$step_line" && "$step_line" -gt "$up_line" ]]; then ok "after that customer's compose up"; else fail "after that customer's compose up"; fi
prod_out=$(env -u TARGETENV -u LABS_CREDENTIALS_TOKEN bash -c "$(declare -f deploy); OLDPWD='$PWD' DEPLOY_DIR='$DEPLOY_DIR' deploy" || true)
assert_contains "$prod_out" "env-file customer/prod.env up" "production still deploys"
assert_not_contains "$prod_out" "labs-admin-credentials" "but never stores a password in GitLab"
assert_not_contains "$prod_out" "LABS_CREDENTIALS_TOKEN" "nor asks for the token"
rc=0; notoken_out=$(env -u LABS_CREDENTIALS_TOKEN TARGETENV=dev bash -c "$(declare -f deploy); OLDPWD='$PWD' DEPLOY_DIR='$DEPLOY_DIR' deploy") || rc=$?
assert_eq "$rc" "4" "a Labs deploy without LABS_CREDENTIALS_TOKEN fails"
assert_contains "$notoken_out" "LABS_CREDENTIALS_TOKEN" "naming it"
assert_not_contains "$notoken_out" "docker compose" "before deploying any customer"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
