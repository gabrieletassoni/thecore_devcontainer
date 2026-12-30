# AGENTS.md — Thecore Backend DevContainer

This file provides guidance for AI agents working in this repository.

## Mandatory Workflow for Features and Codebase Changes

**IMPORTANT**: When asked to implement a new feature or make changes to the codebase, do NOT write code directly. Instead, run the following skills in sequence:

1. `/grill-with-docs` — Gather requirements and clarify ambiguities by asking questions informed by documentation
2. `/to-spec` — Convert the gathered requirements into a Product Requirements Document
3. `/to-tickets` — Break the PRD down into discrete, actionable issues
4. `/tdd` — Implement each issue using Test-Driven Development

Only after completing this sequence should any code be written.

## General Context

See [CLAUDE.md](CLAUDE.md) for the project overview and conventions; topic detail (repository structure, versioning scheme, build workflows, production stack, deployment, testing, security scanning) lives in the `docs/agents/` files its "Read before working on…" table points to.

## Key Architecture Facts for Agents

These are the non-obvious structural decisions that affect how to implement features or fixes:

### Build Pipeline — Single Deep Module
`bin/build-image IMAGE_NAME DOCKERFILE [PRE_BUILD_HOOK]` is the only place that builds, tags a build and pushes it (`DOCKERUSER`, the local tags, the candidate tag). What happens to the tags after the push (`:MAJOR-candidate`, the release tags, the clean-up) is `image-release/release.rb`'s, which reads the candidate tag in the same format (`test/image-release.sh` holds the two together). The four entry points (`build-runtime`, `build-common`, `build-for-dev`, `build-for-deploy`) are one-liners that call it. When adding a new image or changing build behavior, change `bin/build-image` — not the entry points.

Pre-build hooks (optional third arg) live in `bin/hooks/` and run as isolated subprocesses, not sourced.

### Docker Entrypoint — Unconditional Steps
`docker/entrypoint.sh` runs all steps on every container start — convention over configuration:
1. `db:create` — idempotent, fast
2. `db:migrate` — idempotent, fast
3. `thecore:db:seed` — always runs; seed tasks must be idempotent
4. `assets:clobber` — clears compiled assets
5. `assets:precompile` — recompiles from scratch on every start
6. `rails s` — starts the server

There are no `SEED_ON_START` or `RECOMPILE_ASSETS` env var guards — the entrypoint was simplified (commit `afbd82c`).

### Deploy Script — DRY_RUN Seam
`scripts/docker-deploy.sh` exposes a `DRY_RUN=1` environment variable. When set, `remote_exec` and `remote_rsync` log their commands instead of running SSH/rsync. Use this to verify deploy logic in CI previews or local runs without needing SSH access.

### Test Harness
`test/build-image.sh` tests `bin/build-image`. It mocks `docker` and `bin/docker-push.sh` using a temp `$PATH` override. Run with `bash test/build-image.sh` from the repo root.

## Security scanning and agent skills

See `docs/agents/security-scanning.md` and the "Agent skills" section of `CLAUDE.md`. Issues live in this repository's GitHub Issues (`docs/agents/issue-tracker.md`), and the skills come from the `mattpocock-skills` plugin on the host, never vendored here.
