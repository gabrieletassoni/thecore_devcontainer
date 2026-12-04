#!/bin/bash -e
# Old name of entrypoint-jobs.sh, kept for installer compose files that still point here: the worker
# runs Solid Queue's bin/jobs either way. Point the compose file at entrypoint-jobs.sh.

exec /bin/bash "$(dirname "$0")/entrypoint-jobs.sh" "$@"
