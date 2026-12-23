#!/bin/bash
# Warns when the memory limits of a Docker host's containers no longer fit its memory (ADR 0011).
#
# Usage: memory-budget.sh <customer.env>
# docker-deploy.sh runs it on the host, next to the compose files and with the stack's variables
# exported, before `docker compose up`. It adds up the limits of the running containers of the other
# stacks, those of the stack being deployed (as they will be) and a reserve for the system
# (HOST_MEMORY_RESERVE_MB, from the env file too, default 1024). It only reads, and it always exits 0:
# the deploy goes on. So no `-e`, unlike the other scripts: a failed command must not end it.

ENV_FILE="$1"
RESERVE_MB="${HOST_MEMORY_RESERVE_MB:-$(sed -nE 's/^HOST_MEMORY_RESERVE_MB=([0-9]+)[[:space:]]*$/\1/p' "$ENV_FILE" 2>/dev/null | tail -n 1)}"
[[ "$RESERVE_MB" =~ ^(0|[1-9][0-9]*)$ ]] || RESERVE_MB=1024
MB=1048576

not_checked() { echo "Memory limits not checked: $1"; exit 0; }

host_bytes=$(docker info --format '{{.MemTotal}}' 2>/dev/null)
[[ "$host_bytes" =~ ^[1-9][0-9]*$ ]] || not_checked "docker info doesn't say how much memory the host has"

config=$(docker compose -f docker-compose.yml -f docker-compose.net.yml --env-file "$ENV_FILE" config 2>/dev/null) \
    || not_checked "docker compose config failed"
project=$(sed -n 's/^name: *//p' <<<"$config" | head -n 1 | tr -d '"')

# "<service> <bytes>" per service of the stack, 0 without a limit
stack=$(awk '
    /^[^ ]/ { if (service) print service, limit; service = ""; inside = ($0 == "services:"); next }
    inside && /^  [^ ].*:$/ { if (service) print service, limit; service = $1; sub(/:$/, "", service); limit = 0 }
    inside && /^    mem_limit:/ { limit = $2; gsub(/"/, "", limit) }
    END { if (service) print service, limit }' <<<"$config")

ids=$(docker ps -q 2>/dev/null)
# "<project>|/<name>|<bytes>" per running container, 0 without a limit
# shellcheck disable=SC2086 # one argument per id
running=$([[ -z "$ids" ]] || docker inspect --format \
    '{{index .Config.Labels "com.docker.compose.project"}}|{{.Name}}|{{.HostConfig.Memory}}' $ids 2>/dev/null)

unlimited=() others=0 own=0
while IFS='|' read -r owner name bytes; do
    # The stack being deployed is counted once, with its new limits
    [[ -n "$name" && "$owner" != "$project" ]] || continue
    if [[ "$bytes" == 0 ]]; then unlimited+=("${name#/}"); else others=$((others + bytes)); fi
done <<<"$running"
while read -r service bytes; do
    [[ -n "$service" ]] || continue
    if [[ "$bytes" == 0 ]]; then unlimited+=("$service (this stack)"); else own=$((own + bytes)); fi
done <<<"$stack"

host=$((host_bytes / MB)) own=$((own / MB)) others=$((others / MB))
total=$((own + others + RESERVE_MB))
parts="$own MB this stack, $others MB the others, $RESERVE_MB MB for the system"
if ((total > host)); then
    echo "WARNING! The memory limits on this host add up to $total MB, more than its $host MB: $parts."
    echo "The deploy goes on. Lower this stack's limits, or another's, before the host runs out of memory (ADR 0011)."
else
    echo "Memory limits: $total MB of $host MB ($parts)."
fi
if ((${#unlimited[@]})); then
    list=$(printf ', %s' "${unlimited[@]}")
    echo "Not counted, no memory limit: ${list:2}"
fi
exit 0
