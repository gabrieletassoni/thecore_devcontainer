#!/bin/bash -e
# Worker healthcheck: this container's Solid Queue heartbeats in solid_queue_processes
# (healthcheck-jobs.rb). Runs with the app's bundle for the pg gem, without booting Rails.

cd "${THECORE_APP_DIR:-/app}" || exit 1

exec bundle exec ruby /bin/thecore_container/healthcheck-jobs.rb
