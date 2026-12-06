#!/bin/bash -e
# labs-admin-credentials.sh <customer env file>
#
# Keeps a Labs installation's Initial administrator password in a GitLab CI/CD variable of the
# installations/labs group (docs/adr/0010-labs-admin-passwords-in-gitlab-variables.md).
# docker-deploy.sh runs it after `docker compose up` for every customer when TARGETENV=dev.
#
# Variable already there: nothing changes. Missing: a new password is generated, written to GitLab
# first and then set on the installation's lowest-id admin; if setting it fails the variable is
# deleted again, so GitLab never holds a password that is not in effect.
#
# Needs LABS_CREDENTIALS_TOKEN (a group access token of installations/labs), DOCKER_HOST_DOMAIN and
# DOCKER_HOST_PORT (set by docker-deploy.sh); CI_SERVER_URL comes from GitLab CI.

# docker-deploy.sh runs this as `bash labs-admin-credentials.sh`, which ignores the shebang's -e.
set -e

ENV_FILE="$1"
GITLAB_URL="${CI_SERVER_URL:-https://devops.bancolini.com}"
GROUP="${LABS_CREDENTIALS_GROUP:-installations/labs}"
WAIT_SECONDS="${LABS_ADMIN_WAIT_SECONDS:-900}"
POLL_SECONDS="${LABS_ADMIN_POLL_SECONDS:-10}"

fail() { echo "ERROR! $1" >&2; exit 1; }

# Same reading as docker/installation-secrets.sh: last occurrence, no CR, outer quotes dropped.
value_of() {
    sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1 | tr -d '\r' | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}

[[ -n "${LABS_CREDENTIALS_TOKEN:-}" ]] ||
    fail "LABS_CREDENTIALS_TOKEN is not set: a Labs deploy must store its admin password in GitLab (ADR 0010)"
for name in COMPOSE_PROJECT_NAME BE_SUBDOMAIN BASE_DOMAIN; do
    [[ -n "$(value_of "$name")" ]] || fail "$ENV_FILE has no $name"
done

PROJECT="$(value_of COMPOSE_PROJECT_NAME)"
KEY="LABS_ADMIN_PASSWORD_$(echo "$PROJECT" | tr '[:lower:]-' '[:upper:]_')"
VARIABLES_URL="$GITLAB_URL/api/v4/groups/${GROUP//\//%2F}/variables"
CONTAINER="${PROJECT}-backend-1"
BACKEND_URL="https://$(value_of BE_SUBDOMAIN).$(value_of BASE_DOMAIN)"

# gitlab <method> <url> [curl args...]: prints the HTTP status, 000 when GitLab can't be reached.
# The token travels as a header file, never as an argument.
gitlab() {
    local method="$1" url="$2"
    curl -s -o /dev/null -w '%{http_code}' -X "$method" \
        -H @<(printf 'PRIVATE-TOKEN: %s' "$LABS_CREDENTIALS_TOKEN") "${@:3}" "$url" || true
}

# on_host <command>: runs a command on the Docker host; its stdin is the script's.
on_host() { ssh "$DOCKER_HOST_DOMAIN" -p "$DOCKER_HOST_PORT" "$1"; }

status=$(gitlab GET "$VARIABLES_URL/$KEY")
if [[ "$status" == "200" ]]; then
    echo "$KEY is already in $GROUP: $PROJECT's admin password stays as it is"
    exit 0
fi
[[ "$status" == "404" ]] || fail "GitLab answered $status when asked for $KEY in $GROUP"

# A new installation's backend seeds its admin before it gets healthy.
deadline=$((SECONDS + WAIT_SECONDS))
while true; do
    health=$(on_host "docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' $CONTAINER" < /dev/null || true)
    [[ "$health" == "healthy" ]] && break
    [[ "$health" == "none" ]] && fail "$CONTAINER has no healthcheck: can't tell when its admin is seeded"
    (( SECONDS < deadline )) || fail "$CONTAINER is not healthy after ${WAIT_SECONDS}s: $PROJECT's admin password was not set"
    sleep "$POLL_SECONDS"
done

# The Initial administrator: the database's lowest-id admin. The Ruby snippets share this lookup.
FIND_INITIAL_ADMIN='u = User.where(admin: true).order(:id).first'

lookup=$(on_host "docker exec $CONTAINER bin/rails runner '$FIND_INITIAL_ADMIN; puts %Q(ADMIN_EMAIL=#{u.email}) if u'" < /dev/null 2>&1) ||
    fail "looking up $PROJECT's admin failed: $(tail -n 1 <<< "$lookup")"
ADMIN_EMAIL=$(sed -n 's/^ADMIN_EMAIL=//p' <<< "$lookup" | tail -n 1)
[[ -n "$ADMIN_EMAIL" ]] || fail "$PROJECT has no admin: nothing to set a password on"

# 32 characters GitLab can mask, with the upper, lower, digit and symbol the User model asks for.
PASSWORD=""
until [[ "$PASSWORD" =~ [A-Z] && "$PASSWORD" =~ [a-z] && "$PASSWORD" =~ [0-9] && "$PASSWORD" =~ [._-] ]]; do
    PASSWORD=$(LC_ALL=C tr -dc 'A-Za-z0-9._-' < /dev/urandom | head -c 32)
done

status=$(printf '%s' "$PASSWORD" | gitlab POST "$VARIABLES_URL" \
    --data-urlencode "key=$KEY" --data-urlencode "value@-" \
    --data-urlencode "masked=true" --data-urlencode "protected=false" --data-urlencode "raw=true" \
    --data-urlencode "description=Initial administrator of $BACKEND_URL: $ADMIN_EMAIL")
[[ "$status" == "201" ]] ||
    fail "GitLab answered $status when creating $KEY in $GROUP: $PROJECT's admin password was not changed"

# Like the seed, save without validations: an old record's unrelated invalid field must not block
# the change. The runner's output stays out of the job log: Rails logs the UPDATE with the hash.
if ! runner_out=$(printf '%s' "$PASSWORD" | on_host "docker exec -i $CONTAINER bin/rails runner '$FIND_INITIAL_ADMIN; u.password = u.password_confirmation = \$stdin.read; u.save!(validate: false)'" 2>&1); then
    status=$(gitlab DELETE "$VARIABLES_URL/$KEY")
    fail "setting $ADMIN_EMAIL's password on $PROJECT failed: $(grep -v 'encrypted_password' <<< "$runner_out" | tail -n 1)
  $KEY deleted from $GROUP again: GitLab answered $status (204 means deleted)"
fi
echo "$KEY created in $GROUP: $ADMIN_EMAIL on $BACKEND_URL has a new password"
