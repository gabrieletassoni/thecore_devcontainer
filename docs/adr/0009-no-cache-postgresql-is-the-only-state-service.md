# The deploy stack has no cache: PostgreSQL is its only state service

**Status**: accepted (2026-12-05, GitHub #30)

Thecore ADR 0017 moves release/3 to Solid Queue, and its second stage takes Redis out: Action Cable moves to Solid Cable on the app's own connection, and the failed-login limit uses an in-memory store. Its only other user was `thecore_background_jobs`' first-boot import of pending Sidekiq jobs, which reads `REDIS_URL` once and skips itself when it is blank. The ADR's 2026-12-05 amendment lets the devcontainer's compose drop `cache` once every Labs stack has booted the new version once. That had happened by 2026-12-05.

**Decision**: `docker/docker-compose.yml` runs `db`, `backend` and `worker` only. `cache`, `REDIS_URL` and every `depends_on: cache` are removed, and so is `cache` from `docker-compose.net.yml`. `DATABASE_URL` keeps `pool=30`, which leaves room for Solid Cable's connections. This supersedes ADR 0007.

## Consequences

- `docker-deploy.sh` runs `up -d --remove-orphans`, so the next deploy of each stack removes its `cache` container. The image's anonymous `/data` volume is not removed. `docker system prune -f` (without `--volumes`) doesn't remove it either, so it stays dangling on the Docker host until someone deletes it by hand.
- A stack still on a Sidekiq version that gets this compose boots without `REDIS_URL`, so its first boot imports nothing. Deploy this compose only to stacks whose import has already run, or whose Redis is empty.
- Customer installations whose compose is written by hand or comes from a GitLab installer don't receive this file. Each one drops `cache` only on the update after a boot whose import found Redis empty (installer tickets).
- The redis image leaves this repo's deploy and its SBOM inventory. `entrypoint-sidekiq.sh` stays for hand-written installer compose files (ADR 0008).
- Covered by `test/state-services.sh`.
