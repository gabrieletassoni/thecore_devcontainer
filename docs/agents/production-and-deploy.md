# Production stack and deployment

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (production services, runtime environment, secrets, docker-deploy.sh). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

### Production Services (docker-compose.yml)

Three services form the production stack, and PostgreSQL is its only state service: Solid Queue and Solid Cable live in the app's database, so there is no `cache` and no `REDIS_URL` (stage 2 of thecore ADR 0017, `docs/adr/0009-no-cache-postgresql-is-the-only-state-service.md`):
- **db**: PostgreSQL 15, data persisted at `/root/persistence/$COMPOSE_PROJECT_NAME/db`
- **backend**: Rails app — entrypoint runs `db:create`, `db:migrate`, `thecore:db:seed`, `assets:clobber`, `assets:precompile`, sizes Puma (`puma-workers.sh`, see Limits below), then `rails s` (all steps unconditional — convention over configuration)
- **worker**: Solid Queue (`entrypoint-jobs.sh` execs `bundle exec bin/jobs`), waits for backend health before starting. Its healthcheck, `healthcheck-jobs.sh`, is healthy while this container's supervisor and one of its workers have a heartbeat in `solid_queue_processes` within `THECORE_JOBS_HEALTHCHECK_MAX_AGE` (default 150 s) and their pids run in the container; it needs only the app's `pg` gem, no Sidekiq. `stop_grace_period: 30s` lets Solid Queue's 5 s `shutdown_timeout` finish and deregister. `entrypoint-sidekiq.sh` still works (it execs `entrypoint-jobs.sh`) for hand-written installer compose files, whose `sidekiqmon` healthcheck must be replaced by hand. See `docs/adr/0008-worker-runs-solid-queue-healthcheck-on-heartbeat.md`.

When a stack gets this compose for the first time, `docker-deploy.sh`'s `up -d --remove-orphans` removes its old `cache` container. Redis' anonymous `/data` volume stays dangling on the Docker host (the deploy's `docker image prune -f` doesn't remove volumes), so delete it by hand. Deploy it only to a stack that has already booted the Solid Queue version with `REDIS_URL` set, so its first-boot import of pending Sidekiq jobs has run. Hand-written customer compose files keep `cache` until their own empty import; the Thecore Installer drains Redis into Solid Queue inside its own Cold upgrade and drops it in the same update (ADR 0009, 2026-12-20 amendment).

`backend` and `worker` both set `ulimits: nofile: {soft: 65536, hard: 1048576}` — Docker's bare default (1024 soft) is otherwise silently in effect for every container in this stack, which is easy to hit over long uptimes (see `docs/adr/0001-container-nofile-ulimits.md`). A `Dockerfile` `RUN ulimit` would **not** work here — that only affects the build-time layer, not the running container — so this must live in the compose file, which propagates to installations via the same `docker-deploy.sh` rsync-on-redeploy path as every other change here (not retroactively, to containers already running).

Key environment variables required at runtime:
- `SECRET_KEY_BASE` — Rails secret key, from the Docker host's `secrets.env`, never the `.env` file (see below)
- `APP_NAME` — Application name
- `COMPOSE_PROJECT_NAME` — Used for volume namespacing
- `BE_SUBDOMAIN`, `FE_SUBDOMAIN`, `BASE_DOMAIN` — Domain configuration
- `IMAGE_TAG_BACKEND` — Docker image to deploy
- `THECORE_RELEASE_CANDIDATE` — set by `docker-deploy.sh`, never by hand: N when a release candidate `X.Y.Z-rc.N` is installed, else empty

`SECRET_KEY_BASE` does not belong in the installation's `.env` file: `docker-deploy.sh` takes it from the Docker host's `/root/persistence/${COMPOSE_PROJECT_NAME}/secrets.env`, which `installation-secrets.sh` creates on the first deploy by adopting the key in use (the env file's, else the running backend's, else a new one). Set `SECRET_KEY_BASE_ROTATION=<token>` in the `.env` file to rotate it: the old key stays valid for JWTs as `SECRET_KEY_BASE_PREVIOUS` for 60 minutes (model_driven_api >= 3.13.0). See `docs/adr/0004-secret-key-base-lives-on-the-docker-host.md`.

Optional: `ADMIN_PASSWORD` — the first admin's password. If `ADMIN_PASSWORD` is unset or empty, the seed (thecore_auth_commons >= 3.6.2) creates the first admin, `admin@BASE_DOMAIN`, with a random password written to `/root/persistence/${COMPOSE_PROJECT_NAME}/storage/admin_initial_password` on the Docker host (mode `0600`, never logged; or `docker compose exec backend cat storage/admin_initial_password`). Change it after the first login and delete the file. The admin is created only on a database without one, so setting or changing `ADMIN_PASSWORD` later has no effect. Older backends fall back to the fixed `Change#1`, so keep setting it for them. `docker-compose.yml` passes it as `${ADMIN_PASSWORD:-}`, so an unset value is no compose warning.

`backend` and `worker` also load the installation's own `.env` file as `env_file: ${CUSTOMER_ENV_FILE:-/dev/null}` (`docker-deploy.sh` exports `CUSTOMER_ENV_FILE`), so an app can read a variable of its own, set per installation in `vendor/deploytargets/<provider>/<customer>.env`, without adding it to `x-vars`. `x-vars` still wins on any name both define. See `docs/adr/0002-customer-env-file-reaches-containers.md`, tested by `test/deploy-env-passthrough.sh`.

### Limits, Puma workers and connection pools (ADR 0011)

All optional, in the installation's `.env` file. With none set, the containers have no limit and the backend runs one Puma process, as before; the pools are smaller than the old 30 for both services, because each now matches what its processes can use.

| Variable | Default | Effect |
| --- | --- | --- |
| `BACKEND_MEM_LIMIT`, `WORKER_MEM_LIMIT`, `DB_MEM_LIMIT` | none | memory limit of the container (`3g`, `512m`); over it, a process is killed |
| `BACKEND_CPUS`, `WORKER_CPUS`, `DB_CPUS` | none | CPU limit (`2`, `0.5`) |
| `WEB_CONCURRENCY` | worked out | number of Puma workers; set, it always wins |
| `RAILS_MAX_THREADS` | `5` | threads per Puma process |
| `BACKEND_DATABASE_POOL` | threads + 7 | connections per Puma process |
| `WORKER_DATABASE_POOL` | `6` | connections per Solid Queue process (there are four) |
| `DATABASE_POOL` | none | both pools at once, as before; a service's own variable beats it. An installation that sets it keeps that value for both |
| `HOST_MEMORY_RESERVE_MB` | `1024` | memory `memory-budget.sh` keeps for the system |

At every start `puma-workers.sh` (sourced by `entrypoint.sh` just before the server) takes the smallest of:

- memory: (`memory.max` in MB - 300) / 350;
- CPU: `cpu.max`, rounded down;
- connections: (PostgreSQL's `max_connections` - 13 - 4 × the worker's pool) / connections per Puma process, that is the pool, or threads + 7 if that is more. The 13 are PostgreSQL's 3 reserved ones and 10 spare; the 4 are Solid Queue's processes. With the default pool, 6, that is 37 in all.

It runs **one process**, with `WEB_CONCURRENCY` unset, when the result is 1 or less, when the memory or the CPU limit is missing, when a figure can't be read, or with a thecore_auth_commons older than 3.19.0 (each process would have its own failed-login count). One `Puma:` line in the backend's log gives the result and what decided it. No compose file may put `WEB_CONCURRENCY` in `environment:`: it would beat the installation's file. The entrypoint changes the pool only where the compose sets `DATABASE_POOL_OVER_THREADS`: another compose's `DATABASE_URL` stays as it is.

Before each `compose up`, `docker-deploy.sh` runs `memory-budget.sh` on the Docker host. It adds up the limits of the running stacks, of the one being deployed (counted once, with its new limits) and the reserve, and warns when they exceed the host's memory. It lists the containers without a limit as not counted, changes nothing and never stops the deploy.

### The image tag (`THECORE_IMAGE_TAG`)

`app-compile.sh` and `docker-deploy.sh` take the image's tag from the pipeline's variable `THECORE_IMAGE_TAG`, through the same `scripts/image-tag.sh` (#142; spec thecore#68):

| `THECORE_IMAGE_TAG` | Image built or deployed | Recorded as rc |
| --- | --- | --- |
| unset or empty | `backend:<version file>`, as always | none |
| `X.Y.Z-rc.N` | `backend:X.Y.Z-rc.N` | `N` |
| `X.Y.Z` | `backend:X.Y.Z` | none |

- A provider with an `image` file deploys `backend-<image>` instead of `backend`, with the same tag.
- `X.Y.Z` must be the `version` file's and N starts from 1. Any other value stops both scripts with exit 5 before they touch Docker or a host.
- Only the tag changes. The app inside always carries the `version` file's `X.Y.Z`, and the `CI_COMMIT_TAG` build arg stays that version.
- The rc number is a field of its own. In the image it is the label `io.github.gabrieletassoni.thecore.release-candidate`, which a promotion by digest keeps: it says which rc a stable image was. In the deployment it is `THECORE_RELEASE_CANDIDATE` in `backend` and `worker`, which follows the installed tag, so it is empty once the stable tag is deployed. The deploy's log says it too, and `docker ps` shows the tag:

  ```bash
  docker image inspect --format '{{index .Config.Labels "io.github.gabrieletassoni.thecore.release-candidate"}}' IMAGE
  docker compose -p COMPOSE_PROJECT_NAME exec backend printenv THECORE_RELEASE_CANDIDATE   # on the Docker host
  ```
- The image SBOM takes the tag's name: `sbom/image-backend-X.Y.Z-rc.N.cdx.json`.

Tested by `test/image-tag.sh`.

### Deployment Script (`scripts/docker-deploy.sh`)

This script handles multi-customer, multi-provider deployments:
- Reads deploy targets from `vendor/deploytargets/PROVIDER/`
- Each provider directory can have `docker_host` (production) or `docker_TARGETENV_host` (staging, etc.)
- Each `*.env` file in a provider directory represents one customer deployment
- Connects via SSH (`remote_exec`) and rsyncs (`remote_rsync`) compose files, `installation-secrets.sh`, `memory-budget.sh` and `remove-superseded-rcs.sh`, exports the host's `secrets.env` (ADR 0004), then runs `docker compose up -d` with `CUSTOMER_ENV_FILE` set to that customer's `.env` (passed to the containers, see Production Services above)
- After each customer's `compose up` it reclaims disk with `docker image prune -f`: dangling images only, never containers. Several installations share a Docker host (Labs gets every `TARGETENV=dev` deploy), and an overlapping deploy's `worker`/`proxy` sit in Created while its backend turns healthy: the former `docker system prune -f` deleted them (`service "worker" has no container to start`, issue #34). Never prune containers here; tested by `test/deploy-image-prune.sh`
- When `THECORE_IMAGE_TAG` is set, it then runs `docker/remove-superseded-rcs.sh` on the Docker host: a dangling-only prune would keep every `X.Y.Z-rc.N` for ever, because they are tagged. It removes only the same image's rcs older than the installed tag (a stable `X.Y.Z` supersedes all its rcs) that no container names, in any state, and never with `-f`: an overlapping deploy may have just pulled a newer one. Stable tags and other images stay, and it never fails the deploy (`test/image-tag.sh`)
- Set `TARGETENV` environment variable to target non-production environments
- With `TARGETENV=dev` (Labs), after each customer's `compose up` it runs `labs-admin-credentials.sh`: the Initial administrator's password lives in the GitLab group `installations/labs` as `LABS_ADMIN_PASSWORD_<COMPOSE_PROJECT_NAME>`, created with a new password when missing (never rotated while it exists). Needs `LABS_CREDENTIALS_TOKEN` (a group access token of `installations/labs`); without it the Labs deploy exits 4 before deploying any customer, and a failure of the step itself also exits 4. See `docs/adr/0010-labs-admin-passwords-in-gitlab-variables.md`
- Set `DRY_RUN=1` to print all SSH and rsync commands without executing (useful for CI previews or local verification)
