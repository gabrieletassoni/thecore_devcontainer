# The deploy stack has no cache: PostgreSQL is its only state service

**Status**: accepted (2026-12-05, GitHub #30)

Thecore ADR 0017 moves release/3 to Solid Queue, and its second stage takes Redis out: Action Cable moves to Solid Cable on the app's own connection, and the failed-login limit uses an in-memory store. Its only other user was `thecore_background_jobs`' first-boot import of pending Sidekiq jobs, which reads `REDIS_URL` once and skips itself when it is blank. The ADR's 2026-12-05 amendment lets the devcontainer's compose drop `cache` once every Labs stack has booted the new version once. That had happened by 2026-12-05.

**Decision**: `docker/docker-compose.yml` runs `db`, `backend` and `worker` only. `cache`, `REDIS_URL` and every `depends_on: cache` are removed, and so is `cache` from `docker-compose.net.yml`. `DATABASE_URL` keeps `pool=30`, which leaves room for Solid Cable's connections. *(Superseded on 2026-12-23 by ADR 0011: the pool is now per service, threads + 7 for the backend and 6 for the worker.)* This supersedes ADR 0007.

## Consequences

- `docker-deploy.sh` runs `up -d --remove-orphans`, so the next deploy of each stack removes its `cache` container. The image's anonymous `/data` volume is not removed. `docker system prune -f` (without `--volumes`) doesn't remove it either, so it stays dangling on the Docker host until someone deletes it by hand.
- A stack still on a Sidekiq version that gets this compose boots without `REDIS_URL`, so its first boot imports nothing. Deploy this compose only to stacks whose import has already run, or whose Redis is empty.
- Customer installations whose compose is written by hand or comes from a GitLab installer don't receive this file. Each one drops `cache` only on the update after a boot whose import found Redis empty (installer tickets). The Thecore Installer drains it in the same update instead: see the 2026-12-20 amendment.
- The redis image leaves this repo's deploy and its SBOM inventory. `entrypoint-sidekiq.sh` stays for hand-written installer compose files (ADR 0008).
- Covered by `test/state-services.sh`.

## Amendment (2026-12-20): the Thecore Installer drains Redis inside the Cold upgrade

On-premise customers are now run by one Installer (Bancolini's GitLab `installations/docker/thecore-installer`, its ADR 0003; private tracker spec #7564, ticket #7569), and its customers must not need a second release to lose Redis. So the third consequence above no longer waits for "the update after a boot whose import found Redis empty": the Installer's compose has no `cache` and no `REDIS_URL`, and its `bin/update` drains Redis in the same Cold upgrade that brings the Solid backend. With the stack stopped it saves Redis or KeyDB's contents (`SAVE`, the RDB file kept in the update's backup), starts the old image once more as a throwaway container on the new stack's network under the old service name, boots only the new backend with `REDIS_URL` pointing at it (the worker stays off), and lets `thecore_background_jobs`' first-boot `RedisImport` move the pending and scheduled jobs into Solid Queue. Redis must then hold no `queue:*` or `schedule` entries and the import marker `thecore_background_jobs.redis_import_done_at` must be set; the throwaway container is removed and the stack starts without Redis. Otherwise (a job whose class the backend lacks, an import that had already run, Redis unreachable) the update rolls itself back: the previous stack comes back with its Redis loaded from the saved RDB, so no job is lost. This repo's deploy (Labs, `docker-deploy.sh`) is unchanged: its stacks had all imported by 2026-12-05.
