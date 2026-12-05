# The worker runs Solid Queue, its healthcheck reads the heartbeats

**Status**: accepted

Thecore release/3 moves every background job from Sidekiq to Solid Queue in one step (thecore ADR 0017, GitHub #29). The `worker` service ran `bundle exec sidekiq` from a bash that did not `exec` it, and its healthcheck was `bundle exec sidekiqmon | grep $(hostname)`, which needs the sidekiq gem the apps no longer bundle.

**Decision**:

- `worker` runs `docker/entrypoint-jobs.sh`, which `exec`s `bundle exec bin/jobs` (Solid Queue's supervisor, with the dispatcher, worker and scheduler it forks; the queues come from thecore_background_jobs' `config/solid_queue/queue.yml`). The supervisor is the container's main process, so `docker stop`'s SIGTERM reaches it, and `nofile` stays in the compose file (ADR 0001).
- Its healthcheck is `docker/healthcheck-jobs.sh`, a `bundle exec ruby` of `healthcheck-jobs.rb` that only needs the app's `pg` gem (no Rails boot). Healthy when `solid_queue_processes` holds, for this container's hostname (Solid Queue records `Socket.gethostname`, the container id), a `Supervisor(…)` row and a `Worker` row of that supervisor, both with a heartbeat within `THECORE_JOBS_HEALTHCHECK_MAX_AGE` (default 150 s: Solid Queue beats every 60 s and prunes after 5 min) and both pids running in the container. Rows of other containers, or left by a previous run of this one, don't count. A database it can't read is unhealthy.
- `start_period: 120s` covers the Rails boot before the first heartbeat, `timeout: 10s` covers `bundle exec` plus one query.
- `stop_grace_period: 30s`: on SIGTERM the supervisor waits Solid Queue's `shutdown_timeout` (5 s) for its processes, the workers as long for running jobs, then they deregister and unfinished jobs go back to the queue. Docker's 10 s default left no room for the deregistering.
- `entrypoint-sidekiq.sh` stays as a one-line `exec` of `entrypoint-jobs.sh`, for installer compose files written by hand that still point at it; their `sidekiqmon` healthcheck has to change to `healthcheck-jobs.sh` by hand.
- `cache` and `REDIS_URL` stay until stage 2 (GitHub #30). *(Done: ADR 0009 removed them.)*

## Consequences

- Killing the supervisor ends the container (it is PID 1) and `restart: unless-stopped` brings it back. A supervisor that is alive but stuck (stopped, or unable to write heartbeats) turns the container unhealthy after at most 150 s plus three 60 s checks. Docker only reports it: nothing restarts an unhealthy container.
- One worker container per installation, as before. Several worker containers would still each check only their own processes.
- Covered by `test/worker-jobs.sh` (healthcheck against a real PostgreSQL with fresh, stale, absent, foreign and dead-pid rows; entrypoint and compose).
