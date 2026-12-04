#!/bin/bash -e
# Worker: Solid Queue's bin/jobs (supervisor, dispatcher, worker, scheduler), thecore ADR 0017.
# exec, so the supervisor is the container's main process and gets docker's SIGTERM: it then stops
# within Solid Queue's shutdown_timeout, inside the compose file's stop_grace_period.

cd "${THECORE_APP_DIR:-/app}" || exit 1

# Which database, never its password (container logs are read by more people than the secrets).
echo "DATABASE_URL $(sed -E 's#(://[^:/@]*):[^@]*@#\1:***@#' <<<"$DATABASE_URL")"

exec bundle exec bin/jobs
