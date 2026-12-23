# shellcheck shell=bash
# Sizes Puma from the container's own limits (ADR 0011, docs/research/puma-sizing.md). Sourced by
# entrypoint.sh, in the app's folder and with the database up, just before the server starts:
#
# - WEB_CONCURRENCY set and not empty: kept. Else the workers are the smallest of what memory
#   (cgroup memory.max), CPU (cpu.max) and the server's max_connections allow, never less than 1.
# - One worker leaves WEB_CONCURRENCY unset: no cluster, so no master process. The same without a
#   memory or a CPU limit, with a figure that can't be read, or with thecore_auth_commons older than
#   3.19.0, which counts failed logins per process.
# - DATABASE_POOL_OVER_THREADS (set by docker-compose.yml) with no DATABASE_POOL: the pool in
#   DATABASE_URL becomes the threads plus that number.
#
# Prints one line. Never stops the boot: any doubt means one process.

puma_threads="${RAILS_MAX_THREADS:-3}" # config/puma.rb's default
[[ "$puma_threads" =~ ^[1-9][0-9]*$ ]] || puma_threads=""

if [[ -n "${DATABASE_POOL_OVER_THREADS:-}" && -z "${DATABASE_POOL:-}" && -n "$puma_threads" ]]; then
    DATABASE_URL=$(sed -E "s/([?&]pool=)[0-9]+/\1$((puma_threads + DATABASE_POOL_OVER_THREADS))/" <<<"$DATABASE_URL")
    export DATABASE_URL
fi

# Prints "<workers> <what decided>". Runs in a subshell: nothing leaks into the server's environment.
puma_workers() (
    one() { echo "1 $1"; exit 0; }
    cgroup="${CGROUP_ROOT:-/sys/fs/cgroup}"

    memory=$(cat "$cgroup/memory.max" 2>/dev/null) || true
    [[ "$memory" =~ ^[0-9]+$ ]] || one "no memory limit"
    read -r quota period _ < <(cat "$cgroup/cpu.max" 2>/dev/null) || true
    [[ "$quota" =~ ^[0-9]+$ && "$period" =~ ^[1-9][0-9]*$ ]] || one "no CPU limit"
    [[ -n "$puma_threads" ]] || one "RAILS_MAX_THREADS is not a number"

    auth_commons=$(sed -nE 's/^    thecore_auth_commons \(([0-9.]+)\)$/\1/p' Gemfile.lock 2>/dev/null | head -n 1) || true
    [[ -n "$auth_commons" && "$(printf '%s\n' 3.19.0 "$auth_commons" | sort -V | head -n 1)" == 3.19.0 ]] \
        || one "thecore_auth_commons ${auth_commons:-of unknown version}, more need 3.19.0"

    max_connections=$(bundle exec ruby -rpg -e \
        'puts PG.connect(ENV.fetch("DATABASE_URL").sub(/\?.*/, ""), connect_timeout: 5).exec("SHOW max_connections").getvalue(0, 0)' 2>/dev/null) || true
    [[ "$max_connections" =~ ^[0-9]+$ ]] || one "max_connections could not be read"

    # What one Puma process may open: its pool, or its threads plus Action Cable's 7 if that is more.
    per_process=$((puma_threads + ${DATABASE_POOL_OVER_THREADS:-7}))
    pool=$(sed -nE 's/.*[?&]pool=([0-9]+).*/\1/p' <<<"$DATABASE_URL")
    if [[ -n "$pool" ]] && ((pool > per_process)); then per_process=$pool; fi

    worker_pool="${WORKER_DATABASE_POOL:-6}" # Solid Queue: 4 processes with a pool each
    [[ "$worker_pool" =~ ^[1-9][0-9]*$ ]] || worker_pool=6

    by_memory=$(((memory / 1048576 - 300) / 350))
    by_cpu=$((quota / period))
    by_connections=$(((max_connections - 3 - 10 - 4 * worker_pool) / per_process)) # superuser, spare, Solid Queue

    workers=$by_memory decided=memory
    if ((by_cpu < workers)); then workers=$by_cpu decided=CPU; fi
    if ((by_connections < workers)); then workers=$by_connections decided=connections; fi
    if ((workers < 1)); then workers=1; fi
    echo "$workers $decided (memory allows $by_memory, CPU $by_cpu, connections $by_connections)"
)

if [[ -n "${WEB_CONCURRENCY:-}" ]]; then
    echo "Puma: $WEB_CONCURRENCY workers, from WEB_CONCURRENCY"
else
    unset WEB_CONCURRENCY
    read -r puma_count puma_reason < <(puma_workers) || true
    if [[ "${puma_count:-1}" -gt 1 ]]; then
        export WEB_CONCURRENCY="$puma_count"
        echo "Puma: $puma_count workers, decided by $puma_reason"
    else
        echo "Puma: one process, decided by ${puma_reason:-a failed calculation}"
    fi
fi
