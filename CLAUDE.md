# CLAUDE.md — Thecore Backend DevContainer

This file provides guidance for AI assistants working in this repository.

## Mandatory Workflow for Features and Codebase Changes

**IMPORTANT**: When asked to implement a new feature or make changes to the codebase, do NOT write code directly. Instead, run the following skills in sequence:

1. `/grill-with-docs` — Gather requirements and clarify ambiguities by asking questions informed by documentation
2. `/to-spec` — Convert the gathered requirements into a Product Requirements Document
3. `/to-tickets` — Break the PRD down into discrete, actionable issues
4. `/tdd` — Implement each issue using Test-Driven Development

Only after completing this sequence should any code be written.

## Project Overview

This repository builds and publishes the four Docker images (`gabrieletassoni/thecore-runtime`, `gabrieletassoni/thecore-common`, `gabrieletassoni/vscode-devcontainers-thecore`, `gabrieletassoni/thecore`) that provide a standardized development and deployment environment for **Thecore**-based Ruby on Rails applications. It does **not** contain a Rails application itself — it is infrastructure/tooling. GitHub Actions builds all four, runtime first, on every push to `release/3`, once the forge acceptance passed on that commit (the release gate), and pushes them as a candidate; the release tags move to it only when GitLab's acceptance passed on it (the release path).

## Where things are

- `bin/` — build orchestration (`bin/release-gate-summary`, the red gate's summary; `bin/image-release`, candidates and their promotion): `bin/build` runs the four builds (runtime, common, dev, deploy); `bin/build-image IMAGE_NAME DOCKERFILE [PRE_BUILD_HOOK]` owns tagging, `DOCKERUSER` and push
- `Dockerfile.runtime` / `Dockerfile.common` / `Dockerfile.dev` / `Dockerfile.deploy` — the four images: the slim runtime base, the full base (build, CI, dev), the dev image on common, the deploy image on runtime
- `docker/` — production compose files, entrypoints, `puma-workers.sh`, `installation-secrets.sh`, `memory-budget.sh`, `remove-superseded-rcs.sh` (copied into images at `/etc/thecore/docker/`)
- `scripts/` — utility scripts copied into images at `/usr/bin/` (`docker-deploy.sh`, `gem-compile.sh`, …)
- `.devcontainer/` — this repo's own devcontainer, incl. the canonical `heal-stale-containers.sh`, `docker-socket-gid.sh` and `host-identity.sh`
- `workspace-template/` — the single source of every Workspace's devcontainer, `CLAUDE.md` and layout; `scripts/thecore-workspace-render.sh` renders it (both shipped in the dev image); `rails/database.yml` is the standard `database.yml`, `scripts/thecore-workspace-db.sh` the Workspace DB script
- `workspace-tool/` — `thecore-workspace`, the Workspace tool (Ruby, standard library only; `/usr/bin/thecore-workspace` in the dev image): one file per command in `lib/thecore_workspace/commands/`, whose `describe` is the single source of `help`, the generated `CLAUDE.md`'s command section and the guide's command reference
- `workspace-guide/` — the Workspace guide's source, rendered into each Workspace's `docs/guide/`: an index, one folder per task area (`start/`, `daily-work/`, `creating/`, `releasing/`, `maintaining/`), `rules/` (the rule pages the generated `CLAUDE.md` imports), `by-hand/` (one page per skill flow), `reference/` (generated from the command source) and `annexes/` (preparing a machine: Docker in WSL, SSH keys, several GitHub accounts, the VS Code extension by hand; they follow the vendors' current docs); `bin/check-workspace-guide` keeps it consistent
- `submodules/thecore_code_extension/` — VS Code extension (branch `release/3`)
- `maintainer-setup/` — `bin/maintainer-setup`, the maintainer's one-time guided setup of spec #101: acceptance organisation and App, RubyGems trusted publishers, extension registrations (#102)
- `test/` — standalone bash suites; `docs/adr/` — decisions; `docs/research/` — research notes behind them (`puma-sizing.md`; `workspace-alternative-gemfile.md`: how `thecore-workspace link` overlays local ATOMs without touching the real Gemfile, #86); `version` — the major version

## Read before working on…

| Topic | File |
| --- | --- |
| The four images, full annotated file tree | `docs/agents/repository-structure.md` |
| Versioning, building images, new major version, CI/CD, the release path (candidate, promotion), the release gate, the nightly forge acceptance, the maintainer's one-time GitHub and registry setup (`bin/maintainer-setup`), build pipeline, Ruby/Rails pins, submodules | `docs/agents/build-and-release.md` |
| Production compose stack, runtime env vars, `SECRET_KEY_BASE`/`ADMIN_PASSWORD`, `docker-deploy.sh` | `docs/agents/production-and-deploy.md` |
| Dev image shell setup, host identity (rename to the host user, host-side capture), the Workspace template and its renderer, the Workspace guide (organisation, adding a page, the consistency check), the Workspace's Postgres, database names and DB script, `thecore-workspace` (commands, version stamp, bootstrap, forge adapters, adding a command), healing containers left on a deleted network | `docs/agents/devcontainer.md` |
| Running the test suites, what each covers | `docs/agents/testing.md` |
| CodeQL, secret scanning, Dependabot, Trivy | `docs/agents/security-scanning.md` |
| Tickets (GitHub Issues), triage labels, glossary/ADR layout | `docs/agents/issue-tracker.md`, `triage-labels.md`, `domain.md` |

Keep `CLAUDE.md`, or the `docs/agents/` file it points to, accurate whenever the behaviour it describes changes.

## Key Conventions

### Shell Scripts

- All scripts use `#!/bin/bash -e` (exit on first error); the test suites under `test/` use `#!/bin/bash` + `set -euo pipefail` instead, and run every command whose failure is an assertion's outcome behind `|| rc=$?`/`|| true`, so a failing case is counted and the suite goes on
- Of the build scripts, only `bin/build-image` sources `bin/version.sh` and `bin/docker-push.sh`; a workflow that needs the version itself (`main.yml` for the candidate's record, `forge-acceptance.yml` for its local image) sources `bin/version.sh`, never `bin/docker-push.sh`
- Shellcheck annotations (`# shellcheck source=...`) are used for static analysis
- Scripts are designed to be run from the repository root

### Testing

Each file under `test/` is a standalone bash suite; CI doesn't run them (except `ci-versions-drift.sh`, `workspace-guide.sh`, `maintainer-setup.sh` and, in every acceptance run, `forge-acceptance.sh`, `release-gate.sh` and `image-release.sh`), so run them by hand before pushing (`bash test/<suite>.sh`, from the repo root). Only `heal-stale-containers.sh`, `debian-copyright-kept.sh`, `image-stale-gems.sh`, `images.sh`, `host-identity.sh` (its image part), `workspace.sh` (also the devcontainer CLI, via `npx`) and `workspace-tool.sh` need a running docker daemon (`docker-build-context.sh` and `image-sbom.sh` use one for their last part when available, `DOCKER="sudo docker"`); `worker-jobs.sh` needs a PostgreSQL server (`db:5432` by default). What each suite covers: `docs/agents/testing.md`.

### Rules that always apply

- **Images are released only by a promotion** (#118, #119): `main.yml` calls `forge-acceptance.yml` on the same commit and the build job, the only one that pushes, `needs` it and pushes a candidate; GitLab's acceptance tests that digest and `promote.yml` moves the release tags to it. Never push a release tag any other way, by hand included; never add an input, flag or condition that skips it (the only one is `promote.yml`'s `without_gitlab`, for a start by hand while GitLab is down), nor a job that pushes without it (`test/release-gate.sh`), and never give the acceptance `main.yml`'s concurrency group (deadlock). A red night is fixed by pushing the fix: its own run goes on to the release once green. The acceptance's script, `bin/forge-acceptance`, creates and deletes real repos: never run it by hand against a real forge, and never loosen the names it may delete (#93, `test/forge-acceptance.sh`, `docs/agents/build-and-release.md`, "Release path", "Release gate" and "Nightly forge acceptance").
- Ruby and Rails never float: the `FROM` of both bases (`Dockerfile.common`, `Dockerfile.runtime`, its slim variant) names the same full Ruby patch, equal to the host apps' `.ruby-version`, both pin RubyGems/Bundler 4.0.20, and `Dockerfile.dev` installs Rails `~> 8.1.4, >= 8.1.4.1`; bump both by hand together with the apps (ADR 0003, `test/version-pins.sh`). The Ruby patch and the `postgres` image (compose files, the Workspace template's `db` included, and `forge-acceptance/gitlab-ci.yml`) also equal the ATOM CI line's `ci/versions.yml` (thecore `atom-ci/v3`): `bin/check-ci-versions` fails CI on drift, so bump the line and this repo together.
- `SECRET_KEY_BASE` never goes in an installation's `.env` file: it lives in the Docker host's `secrets.env` (ADR 0004).
- A Labs deploy (`TARGETENV=dev`) keeps the Initial administrator's password in the GitLab group `installations/labs` and fails without `LABS_CREDENTIALS_TOKEN`; customer deploys never touch it (ADR 0010, `test/labs-admin-credentials.sh`).
- The deploy image `thecore` is built on the slim `thecore-runtime`: no compiler, `-dev` package, git, ssh, sudo, Docker CLI or editor there. A runtime library an app needs is added to `Dockerfile.runtime`, never a build tool; its size has a budget in `test/images.sh`, raised only deliberately (#78).
- The dev image is the ATOM CI line's job image and CI never runs devcontainer features: whatever a job needs (build tools, git, ssh, rsync, sudo, the Docker CLI with buildx and compose) lives in `thecore-common`, never in a feature. No Docker engine or containerd, no developer conveniences (lsof, htop, editors, jq, …: Workspace devcontainer features), none of the research's "drop" packages and no bundled `thecore.vsix` in any image; the dev image's global gems are rake, the pinned Rails, foreman, rufo, and thecore_generators with the rubocop pair it names, only (#79, #92, `test/images.sh`). thecore_generators is pinned exactly by `Dockerfile.dev`'s `ARG THECORE_GENERATORS_VERSION`: publish that version first, `bin/thecore-generators-gem <checkout>` gives an unpublished one to local builds only (`docs/agents/build-and-release.md`).
- Both bases keep `/usr/share/doc/*/copyright` (the OS packages' only licence data, read by SBOM and licence scanners): clean `/usr/share/doc` around them, never `rm -rf` it (#28, `test/debian-copyright-kept.sh`).
- `docker-build.sh` builds with `docker/dockerignore.default` when the project has no `.dockerignore`, and never pushes an image containing `vendor/external`, `vendor/submodules` or `.env*` (`scripts/image-forbidden-paths.sh`; #27, `test/docker-build-context.sh`). The default must never exclude `vendor/bundle` or `vendor/custombuilds`.
- `docker/Dockerfile` builds in two stages: `bundle install` on `thecore-common` with the deploy image's bundle settings, then the app with its bundle copied onto `thecore`. It runs `bundle clean` right after `bundle install`: the apps' CI cache brings gem versions the lock no longer selects, and scanners report them. Never `--force` (without a bundle path it would remove the image's own gems). An app with its own `Dockerfile` must do the same, two stages and `bundle clean` (#65, #78, `test/image-stale-gems.sh`, `test/images.sh`).
- After the push, `docker-build.sh` writes the image SBOM (`sbom/image-<repo>-<tag>.cdx.json` + `.sha256`, Trivy CycloneDX 1.7 of the pushed tag) and the Trivy scan of its digest (`security-reports/trivy-image-<repo>.json`) with the Trivy pinned by digest in the ATOM CI line's `ci/versions.yml`, never a second pin: no SBOM fails the build, the scan never does (`scripts/image-sbom.sh`; #26, `test/image-sbom.sh`).
- `ulimits: nofile` must live in the compose file, never a `Dockerfile` `RUN ulimit` (ADR 0001).
- `.devcontainer/heal-stale-containers.sh` is the canonical copy: change it here, run `test/heal-stale-containers.sh`, then copy it everywhere (ADR 0005). Same for `.devcontainer/docker-socket-gid.sh` with `test/docker-socket-gid.sh` (ADR 0006), and `.devcontainer/host-identity.sh` with `test/host-identity.sh` (#74).
- Every Workspace's devcontainer, `CLAUDE.md` and layout come from `workspace-template/`, rendered by `scripts/thecore-workspace-render.sh`: `generated/` is always rewritten, `owned/` created once and never overwritten. Change the template, never a rendered Workspace, and run `test/workspace.sh` (spec #75). The working rules live once, for humans, in `workspace-guide/rules/`; the generated `CLAUDE.md` imports every rule page and adds only the agent section: a new rule page goes into its imports too (#85). The Workspace guide (`workspace-guide/`) is plain English Markdown with relative links only and no private names; `bin/check-workspace-guide` (blocking in CI, `test/workspace-guide.sh`) fails when a command is missing from the guide's reference or `CLAUDE.md`'s command section, a rule page isn't imported or a non-rule page is, a skill flow lacks its by-hand page, a link, reference or anchor is broken, a page has raw HTML, or a link or any host named, in code too, is outside the public allowlist: a new command, rule or skill flow is not done until the guide and the check cover it (spec #77, `docs/agents/devcontainer.md`, "Workspace guide"). No other repo has a devcontainer template: the extension's is gone (thecore_code_extension#55), thecore's `samples/devcontainer/` too.
- `thecore-workspace` (`workspace-tool/`) uses only Ruby's standard library and is described only by its command source: each command's `describe` feeds `help` and, through the renderer's `help --markdown`, the generated `CLAUDE.md`'s command section; no other user-facing reference describes a command by hand (the guide's task pages show when to run one and link the reference; `docs/agents/devcontainer.md` documents how each one works, for maintainers: keep it in step). The version stamp `.thecore-workspace-stamp.json` is read and written only by the tool; `update` refuses, naming them, while a stamped file or `.gitignore`'s generated block differs or a file was added in a generated folder, and never gets a force flag (#90). A new command gets its section in `test/workspace-tool.sh`, which also runs rubocop on the tool (spec #76, `docs/agents/devcontainer.md`, "thecore-workspace"). The tool adds an ATOM to an app's Gemfile only as `gem "NAME", "~> X.Y"`, inside its private server's single `source … do` block (`GemfilePin`, the line's pin check form); the rendered derived Dockerfile sets `BUNDLE_APP_CONFIG=.bundle` so every app's own `.bundle/config` counts (#88). `link` never writes an app's real `Gemfile` or `Gemfile.lock`: it adds an ignored `Gemfile.workspace` chosen by Bundler's local settings `gemfile` (absolute path) and `version system`, both needed for `bin/rails` to use it (#89). `--new` (#92) generates only with the image's pinned thecore_generators, writes no content of its own, and takes the required checks from the generated CI (`CiChecks::LINE_JOBS` moves with the ATOM CI line's jobs).
- Workspace databases are named from the folder (`<folder under apps/, atoms/ or worktrees/>_dev`/`_test`, `-` → `_`) by both `workspace-template/rails/database.yml` and `scripts/thecore-workspace-db.sh`: change them together. The Workspace's `db` has trust auth, so it never publishes a port, and `app` never gets a `DATABASE_URL` (spec #75, `test/workspace.sh`).
- A Workspace devcontainer gets the developer's tools only from devcontainer features (`docker-outside-of-docker`, which replaces `docker-socket-gid.sh` and ADR 0006 there, `common-utils` with `username: none` and no zsh, `apt-packages`, `node`, `github-cli`, glab, `python` for Odooly, `claude-code`), each pinned by major and locked in `workspace-template/generated/.devcontainer/devcontainer-lock.json`: regenerate the lock whenever they change (`docs/agents/devcontainer.md`). The lock never covers the tools `python` installs, so its `toolsToInstall` pins Odooly to an exact version (#136). Selenium and OpenLDAP run only under the compose profile `system-tests`; a Workspace extends the stack in `WORKSPACE.compose.yml` and the image in `WORKSPACE.packages`, never in generated files (#84, `test/workspace.sh`).
- The dev image's `.bashrc` never runs `chown` and never names `vscode`: identity comes from the rename at build time (`scripts/thecore-host-user.sh`), never from fixing ownership at start (#74, `test/host-identity.sh`).
- Never use a `dependabot.yml` version-update config; pin Trivy's actions by commit SHA; never bypass secret push protection — remove and rotate the secret.
- The `worker` runs Solid Queue (`bin/jobs`), never Sidekiq; its healthcheck reads this container's heartbeats in `solid_queue_processes` with the `pg` gem only (ADR 0008, `test/worker-jobs.sh`).
- Puma's workers come from the container's own limits, worked out by `docker/puma-workers.sh` at every start: never `WEB_CONCURRENCY` in a compose `environment:`, no limits means one process (ADR 0011, `test/puma-workers.sh`, `test/deploy-limits.sh`).
- The deploy stack has no `cache` and no `REDIS_URL`: PostgreSQL is its only state service (Solid Queue and Solid Cable live in the app's database; ADR 0009, `test/state-services.sh`).
- `docker-deploy.sh` cleans up with `docker image prune -f` and, only when the pipeline gives the tag, with `docker/remove-superseded-rcs.sh`, the same image's older `-rc.N` tags no container names; never a forced removal, nor a prune or removal of containers: a shared Docker host (Labs) has other installations' deploys in flight (#34, #142, `test/deploy-image-prune.sh`, `test/image-tag.sh`).
- The app image's tag comes only from `scripts/image-tag.sh`, for build and deploy alike: the pipeline's `THECORE_IMAGE_TAG` (`X.Y.Z-rc.N` or `X.Y.Z`, matching the version file), else the version file. The app inside always reports the version file's `X.Y.Z`; the rc number is a field of its own (#142, `docs/agents/production-and-deploy.md`, "The image tag").
- All entrypoint steps (seed, asset clobber, asset precompile) run unconditionally on every start — seed tasks must be idempotent.
- Entrypoints never print credentials: `DATABASE_URL` is logged with its password masked (`postgres://user:***@host/db`, `test/worker-jobs.sh` checks every `docker/*.sh`).

## What NOT to Change

- Do not modify `version` without understanding the branching model (major versions = new release branches)
- Do not add application code here — this is infrastructure only
- The `scripts/` directory contents become part of the Docker images; changes affect all Thecore apps
- `docker/docker-compose.yml` and `docker/docker-compose.net.yml` are deployed directly to production servers via `docker-deploy.sh`

## Branch Strategy

- `master` — stable mainline
- `release/N` — active development branch for major version N (current: `release/3`)
- Feature branches should be created from the active release branch

When working on this repository as an AI assistant, develop on the designated feature branch and push when complete.

## Agent skills

### Issue tracker

Tasks, issues, bugs, tickets and specs for this repository live **only** in its GitHub Issues
(`gabrieletassoni/thecore_devcontainer`), handled with the `gh` CLI. See `docs/agents/issue-tracker.md`.

**Mandatory rule.** Whenever a skill or development work creates, reads, updates, comments on,
assigns, blocks or closes a task, issue, bug, ticket or spec (for example /to-tickets, /to-spec,
/triage, /wayfinder, /implement, /diagnosing-bugs, /code-review, closing a piece of work, a bug found
during a session), do it in this repository's GitHub Issues following `docs/agents/issue-tracker.md`.
Never use private tracker, `.scratch/` or local Markdown files as a tracker: private tracker is only for the repositories
on Bancolini's GitLab. `#123` means a GitHub issue number of this repository. If `gh` doesn't work,
stop and say so instead of falling back to another tracker.

### Triage labels

The five canonical triage roles map to GitHub labels with the same name (`needs-triage`,
`needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root, created lazily when the first
term or decision is resolved. See `docs/agents/domain.md`.

### Skills

Matt Pocock's skills come from the `mattpocock-skills` Claude Code plugin installed on the
developer's **host** (`claude plugins install mattpocock-skills`, official marketplace), never
vendored here: no `.agents/skills/`, `.claude/commands/` or `skills-lock.json`. Its `ask-matt` skill
maps how the skills connect.
