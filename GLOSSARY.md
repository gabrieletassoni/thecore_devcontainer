# GLOSSARY.md — Thecore Backend DevContainer

Comprehensive project context for AI agent skills (grill-with-docs, to-spec, to-tickets, tdd).

---

## Purpose

This repository builds and publishes four Docker images that form the standard environment for **Thecore**-based Ruby on Rails applications. It contains no application code — only infrastructure, build tooling, runtime scripts, and a VS Code extension.

---

## Images Produced

| Image | Docker Hub Tag | Base | Purpose |
|---|---|---|---|
| `Dockerfile.runtime` | `gabrieletassoni/thecore-runtime` | `ruby:3.3.<patch>-slim-bookworm` | **Runtime base**: only what a running app needs (runtime libraries, ping, poppler, ImageMagick, libvips, smbclient, curl, en_US.UTF-8); no compiler, `-dev` package, git, ssh, sudo, Docker CLI or editor |
| `Dockerfile.common` | `gabrieletassoni/thecore-common` | `ruby:3.3.<patch>-bookworm` | **Full base**: build, CI and development: Ruby 3.3 (same patch), build toolchain, APT packages, shared scripts |
| `Dockerfile.dev` | `gabrieletassoni/vscode-devcontainers-thecore` | `thecore-common` | Full dev environment and ATOM CI job image: Docker CLI, Rails tools; a Workspace devcontainer adds the developer's tools (docker-outside-of-docker, common-utils, apt-packages, node, gh, glab, odooly, claude) from pinned, locked features |
| `Dockerfile.deploy` | `gabrieletassoni/thecore` | `thecore-runtime` | **Deploy image**: Rails server + Solid Queue worker, on the slim runtime base |

Build order is always: **runtime → common → dev → deploy**. Both bases name the same Ruby patch and RubyGems/Bundler 4.0.20, so gems built on the full base load on the runtime base (ADR 0003).

**Candidate**: a build of the four images that `main.yml` pushed under `:3-candidate` and `:3-candidate-<run id>-<attempt>` only, named by the digest of its dev image, kept 14 days.

**Release candidate (rc)**: a version of a host app offered to the testers, named by its tag `X.Y.Z-rc.N`, the image's too; the app inside reports `X.Y.Z` (#142, spec thecore#68). It reaches the test server only, never a customer. Nothing to do with a **candidate**, which is a build of this repository's images.

**Stable release**: the version `X.Y.Z` of a host app that customers may receive, always a release candidate that the testers accepted.

**Testers' OK**: the testers' written acceptance, on the release's ticket, of one exact release candidate. An OK for `rc.1` says nothing about `rc.2`.

**Release evidence**: the test, security and SBOM reports produced with a release candidate and kept forever with the stable release it becomes.

**Promotion** (of a host app): the act of a Maintainer that turns an accepted release candidate into the stable release, with the very image the testers tried (the ATOM CI line's `atom-ci-promote`, thecore ADR 0021).

**Promotion** (of this repository's images): moving the release tags (`:3`, `:latest`, `:3.YEAR.MONTH.DAY`) of the four images to a candidate that passed the forge acceptance on GitLab, at the same digests; the only way an image is released (`promote.yml`, #119).

**Workspace guide**: the complete, AI-free entry point for working in a Workspace (spec #77): plain English Markdown in `workspace-guide/` (index, task folders `start/`, `daily-work/`, `creating/`, `releasing/`, `maintaining/`, the rule pages in `rules/`, one **by-hand page** per skill flow in `by-hand/`, the command **reference** generated from the command source, the **annexes** in `annexes/` on preparing a machine: Docker in WSL, SSH keys, several GitHub accounts, the VS Code extension by hand), rendered into each Workspace's `docs/guide/`. The generated `CLAUDE.md` imports only its rule pages.

**Guide consistency check**: `bin/check-workspace-guide`, blocking in CI: every command in the reference and `CLAUDE.md`'s command section, every rule page imported and nothing else from the guide, a by-hand page per skill flow, links and anchors that resolve, no link outside the public allowlist. A new command, rule or skill flow is done only when the guide and the check cover it.

**Linked app**: a host app (or a ticket's worktree of one) that `thecore-workspace link` runs on the Workspace's local checkout of one or more ATOMs instead of the published gems, through an ignored `Gemfile.workspace`; its real `Gemfile` and `Gemfile.lock` never change. `unlink` puts it back.

**Two-stage app build**: an app image compiles its gems on `thecore-common` (stage one: `bundle install` with the deploy image's bundle settings, `bundle clean`) and copies the app with its bundle onto `thecore` (stage two), which has no compiler. `docker/Dockerfile` does it; an app with its own Dockerfile must do the same.

## Workspaces

**Workspace**: the parent folder of a Thecore major's repos and its umbrella repo; its shape comes from `thecore-workspace` and `workspace-template/`. Not a monorepo: every other repo stays separate, a submodule. _Avoid_: monorepo, parent repo.

**Umbrella**: the Workspace's own git repo, which records the host apps, ATOMs and companions as submodules. Not a release record.

**Host app**: a product or customer Rails app built on Thecore, under a Workspace's `apps/`.

**ATOM**: a reusable Thecore gem (a Rails engine), under a Workspace's `atoms/`, checked out once for every host app.

**Companion**: a Workspace repo that is neither a host app nor an ATOM (the development tools, the base installer), under `companions/`.

**Version stamp**: `.thecore-workspace-stamp.json` in the umbrella: which thecore_devcontainer version generated the Workspace's files, and their checksums, so `update` sees a hand edit.

**Command source**: each `thecore-workspace` command's `describe` block, the one text from which `help`, the generated `CLAUDE.md`'s command section and the guide's reference are printed.

**Forge**: the service that hosts the repos, GitHub or GitLab, on whatever host.

The seeded glossary of every Workspace (`workspace-template/owned/GLOSSARY.md`) defines the terms its developers need, in the same words.

---

## Repository Layout

```
thecore_devcontainer/
├── bin/
│   ├── build                  # Runs the four builds in order: runtime, common, dev, deploy
│   ├── build-runtime          # Builds thecore-runtime
│   ├── build-common           # Builds thecore-common
│   ├── build-for-dev          # Builds the dev image
│   ├── build-for-deploy       # Builds deploy image
│   ├── version.sh             # Exports $MAJOR, $DOCKERVERSION (sourced, not called)
│   ├── docker-push.sh         # Pushes $DOCKERTAG's candidate tag (sourced, not called)
│   └── increment_version.sh
├── scripts/                   # Copied into images at /usr/bin/
│   ├── app-compile.sh         # Builds application Docker image from within dev env
│   ├── image-tag.sh           # The app image's tag: the pipeline's THECORE_IMAGE_TAG or the version file (sourced)
│   ├── docker-build.sh        # Docker build + push wrapper (used in CI pipelines)
│   ├── image-forbidden-paths.sh # fails on vendor/external, vendor/submodules, .env* in an image
│   ├── image-sbom.sh          # image SBOM (blocking) + Trivy scan (never blocking) of the pushed image
│   ├── docker-deploy.sh       # Multi-customer SSH deploy via docker compose
│   └── gem-compile.sh         # Builds and pushes Ruby gems
├── docker/                    # Copied into images at /etc/thecore/docker/
│   ├── Dockerfile             # Default app Dockerfile: the two-stage app build
│   ├── docker-compose.yml     # Production stack: db, backend, worker
│   ├── docker-compose.net.yml # Adds nginx-proxy + Let's Encrypt
│   ├── docker-compose.build.yml
│   ├── entrypoint.sh          # Rails startup: db:create, migrate, [seed if SEED_ON_START=true], [assets unless compiled], server
│   ├── puma-workers.sh        # Puma workers and pool from the container's limits, sourced by entrypoint.sh (ADR 0011)
│   ├── installation-secrets.sh  # SECRET_KEY_BASE in the host's secrets.env, run by docker-deploy.sh (ADR 0004)
│   ├── remove-superseded-rcs.sh  # Removes the rcs the installed tag supersedes from the Docker host, run by docker-deploy.sh (#142)
│   ├── memory-budget.sh       # Warns when the limits exceed the host's memory, run by docker-deploy.sh (ADR 0011)
│   ├── entrypoint-jobs.sh     # Worker startup: exec bundle exec bin/jobs (Solid Queue)
│   ├── entrypoint-sidekiq.sh  # Old name, execs entrypoint-jobs.sh (hand-written installer composes)
│   └── healthcheck-jobs.{sh,rb}  # Worker healthcheck on this container's Solid Queue heartbeats (ADR 0008)
├── os/
│   ├── 02nocache              # Disables APT caching (copied into images)
│   └── 01_nodoc               # Skips doc installation via dpkg (copied into images)
├── submodules/
│   └── thecore_code_extension/  # VS Code extension (git submodule, branch release/3)
├── .devcontainer/             # VS Code devcontainer for working on this repo itself
│   ├── Dockerfile             # Docker-in-Docker setup
│   ├── devcontainer.json
│   └── library-scripts/
├── .github/workflows/main.yml # CI: push to release/3, nightly, or manual trigger
├── Dockerfile.runtime
├── Dockerfile.common
├── Dockerfile.dev
├── Dockerfile.deploy
├── docs/adr/                  # Architecture decision records
├── test/                      # Shell test suites (bash test/<name>.sh)
├── version                    # Single line: current major version (e.g. "3")
└── README.md
```

---

## Versioning

Format: `MAJOR.YEAR.MONTH.DAY`

- `MAJOR` — read from the `version` file (currently `3`)
- Date components — computed at build time in `bin/version.sh`
- Example: `3.2026.6.9`

Each released image is tagged `:latest`, `:MAJOR`, and `:MAJOR.YEAR.MONTH.DAY`. A build is pushed as `:MAJOR-candidate-<run id>-<attempt>` only, and `:MAJOR-candidate` names the latest one; a promotion gives it the release tags.

`bin/version.sh` exports: `$MAJOR`, `$MINOR`, `$PATCH`, `$BUILD`, `$DOCKERVERSION`.

---

## Build System

### Entry Points

```bash
./bin/build              # All four images, runtime first
./bin/build-runtime      # thecore-runtime only
./bin/build-common       # thecore-common only
./bin/build-for-dev      # dev image only (with the published thecore_generators only)
./bin/build-for-deploy   # deploy image only
```

### Deep Module: `bin/build-image`

`bin/build-image IMAGE_NAME DOCKERFILE [PRE_BUILD_HOOK]` is the single build module, and pushes a candidate. All four entry points delegate to it. It owns: DOCKERUSER, the local tags (`:latest`, `:MAJOR`, `:DOCKERVERSION`), the candidate tag (`:MAJOR-candidate-$CANDIDATE`, the only one it pushes), build-arg injection, and push mechanics. Override `DOCKERUSER` via env var for forks.

### Conventions

- All build scripts use `#!/bin/bash -e` (exit on first error); the tests under `test/` use `#!/bin/bash` + `set -euo pipefail`.
- Of the build scripts, only `bin/build-image` sources `bin/version.sh` and `bin/docker-push.sh`; a workflow that needs the version itself also sources `bin/version.sh`.
- Pre-build hooks live in `bin/hooks/`. Currently: `bin/hooks/published-gem.sh` (removes a locally built thecore_generators gem, `bin/thecore-generators-gem`'s, so a pushed image only takes the published one, #92; the extension itself is not packaged or bundled, #79).
- All `docker build` commands pass `--build-arg THECORE_VERSION="${MAJOR}"` (enforced inside `bin/build-image`).

---

## Scripts (copied into images at `/usr/bin/`)

### `docker-build.sh`
Builds and pushes a Docker image inside a CI pipeline (GitLab CI context):
- Reads `$CI_PROJECT_DIR`, `$IMAGE_TAG_BACKEND`, `$CI_REGISTRY*` variables.
- Takes `$1` = Dockerfile path, `$2` = version tag.
- Runs `docker build` with `--network=host`, `--no-cache`, `--pull`.
- Passes `--build-arg CUSTOMBUILDDIR=./vendor/custombuilds/<dirname>/` and `--build-arg CI_REGISTRY_IMAGE` and `--build-arg CI_COMMIT_TAG`.
- For a release candidate (`THECORE_RELEASE_CANDIDATE`, from `app-compile.sh`), labels the image with its number: `io.github.gabrieletassoni.thecore.release-candidate=N` (#142).
- When the project has no `.dockerignore`, copies `/etc/thecore/docker/dockerignore.default` in for the build and removes it afterwards; a project's own `.dockerignore` is kept as it is (#27).
- Before login and push, runs `image-forbidden-paths.sh` on the built image: the build fails, and nothing is pushed, if the image contains `vendor/external`, `vendor/submodules` or a `.env*` file (#27).
- Logs in to `$CI_REGISTRY` and pushes.
- After the push, the image SBOM step: runs `image-sbom.sh` on the pushed tag (#26).

### `image-forbidden-paths.sh`
`image-forbidden-paths.sh IMAGE` lists the image filesystem with `docker create` + `docker export` (never starts it, needs no shell inside it) and exits 1 naming any `vendor/external`, `vendor/submodules` or `.env*` path (empty directories included); gem, node and system files (`vendor/bundle`, `node_modules`, `usr/`) are ignored. Prints paths only, never contents.

### `image-sbom.sh`
`image-sbom.sh IMAGE:TAG`, the image SBOM step of `docker-build.sh` (#26, thecore ADR 0016): with the Trivy the ATOM CI line pins by digest (`ATOM_CI_TRIVY_IMAGE`, else read from `ATOM_CI_VERSIONS_FILE` or `ATOM_CI_VERSIONS_URL`, the same variables as `bin/check-ci-versions`), writes the CycloneDX 1.7 **image SBOM** of the pushed tag as the registry serves it (`sbom/image-<repo>-<tag>.cdx.json` + `.sha256`; missing = the build fails) and Trivy's vulnerability scan of the digest it records (`security-reports/trivy-image-<repo>.json`, a Security report, never blocking: OS packages are never gated, ADR 0015).

### `app-compile.sh`
Run from inside a Thecore Rails app repo to build its application image:
- Reads version from a local `version` file.
- Sets `IMAGE_TAG_BACKEND=${CI_REGISTRY_IMAGE}/backend:$IMAGE_TAG`, the tag from `image-tag.sh`.
- Falls back to `/etc/thecore/docker/Dockerfile` (the two-stage app build) if no `Dockerfile` present in `$CURDIR`.
- Delegates to `docker-build.sh`, next to it.

### `image-tag.sh`
Sourced by `app-compile.sh` and `docker-deploy.sh` with the `version` file's content, so that build and deploy agree on the tag (#142): the pipeline's `THECORE_IMAGE_TAG` (`X.Y.Z-rc.N` or `X.Y.Z`, whose `X.Y.Z` must be the version's, else exit 5), or the version when it is not set. Exports `IMAGE_TAG` and `THECORE_RELEASE_CANDIDATE` (N, or empty). See `docs/agents/production-and-deploy.md`, "The image tag".

### `docker-deploy.sh`
Multi-customer, multi-provider deployment via SSH:
- Reads deploy targets from `vendor/deploytargets/PROVIDER/`.
- Each provider directory contains a `docker_host` file (production) or `docker_${TARGETENV}_host` (staging, etc.).
- Each `*.env` file in a provider dir = one customer deployment.
- Optionally reads `vendor/deploytargets/PROVIDER/image` to build a custom `IMAGE_TAG_BACKEND`.
- Connects via SSH, rsyncs `docker-compose.yml` + `docker-compose.net.yml` + `installation-secrets.sh` + `memory-budget.sh` + `remove-superseded-rcs.sh`, exports the host's `secrets.env` (ADR 0004), warns if the memory limits exceed the host's memory (ADR 0011), runs `docker compose up -d`.
- Set `THECORE_IMAGE_TAG` to deploy the image of that tag instead of the version's (`image-tag.sh`); the release candidates it supersedes then leave the host (`docker/remove-superseded-rcs.sh`).
- Set `$TARGETENV` to target non-production environments.
- Set `DRY_RUN=1` to print all SSH and rsync commands without executing them (useful for verifying deploy logic in CI preview or locally).

### `gem-compile.sh`
Builds and pushes a Ruby gem:
- Runs `gem build *.gemspec` + `gem push`.
- If `$GITLAB_GEM_REPO_TARGET` is set, pushes to that host instead of rubygems.org.
- Requires `$GEM_HOST_API_KEY` for private registries.

---

## Dockerfile Details

### `Dockerfile.runtime` (Runtime base)
- From `ruby:3.3.<patch>-slim-bookworm`, the same patch as `Dockerfile.common` (`test/version-pins.sh`, `bin/check-ci-versions`)
- Copies `os/` config files, `scripts/` → `/usr/bin/`, `docker/` → `/etc/thecore/docker/`
- Installs only the runtime libraries of the gems the apps load (libpq5, libxml2, libxslt1.1, libyaml, libffi8, libvips42, zlib, OpenSSL), `iputils-ping`, `poppler-utils`, `imagemagick`, `smbclient`, `ca-certificates`, `curl` (the deploy compose's default backend healthcheck) and `locales` with only en_US.UTF-8 generated
- Keeps `/usr/share/doc/*/copyright`; RubyGems and Bundler 4.0.20
- Its size has a budget in `test/images.sh`, raised only deliberately

### `Dockerfile.common` (Full base)
- From `ruby:3.3.<patch>-bookworm`, the patch pinned to the apps' `.ruby-version` (`docs/adr/0003-ruby-and-rails-versions-pinned.md`)
- Copies `os/` config files, `scripts/` → `/usr/bin/`, `docker/` → `/etc/thecore/docker/`
- Everything the runtime base has (same runtime libraries and tools, en_US.UTF-8 generated only), plus the full Ruby image's build toolchain and headers, `build-essential`, git, openssh-client, rsync, sudo, wget, unzip, gnupg, procps, and the Docker CLI with the buildx and compose plugins from Docker's apt repository (no engine, no containerd)
- No developer conveniences (lsof, htop, strace, editors, jq, zip, iproute2, …): a Workspace gets them from devcontainer features (#79): `common-utils` (`username: none`, no zsh) and `apt-packages`, next to `docker-outside-of-docker` (the host daemon; replaces `docker-socket-gid.sh`, ADR 0006 superseded in Workspaces), `node`, `github-cli`, a glab feature, `python` (`os-provided`, for Odooly, #136) and `claude-code`, pinned by major and locked in the template's `devcontainer-lock.json` (#84)
- RubyGems and Bundler 4.0.20, as in the runtime base
- Sets `LC_ALL`, `LANG`, `LANGUAGE` to `en_US.UTF-8`
- Exposes port `3000`

### `Dockerfile.dev` (Dev Environment)
- From `gabrieletassoni/thecore-common:${THECORE_VERSION}`
- The ATOM CI line's job image: everything a job needs comes from `thecore-common`, never from devcontainer features (CI never runs them)
- Installs Ruby gems: `rake`, `rails ~> 8.1.4, >= 8.1.4.1` (minimum 8.1 patch, never 8.2; `docs/adr/0003-ruby-and-rails-versions-pinned.md`), `foreman`, `rufo`, and thecore_generators at an exact version with the rubocop and rubocop-rails it names (what `add-app --new` and `add-atom --new` generate with, #92); `/usr/local/bundle` is made 1777 in the same layer
- Creates the `docker` group and user `vscode` with passwordless sudo and docker group membership; the published image runs as `vscode` (CI jobs)
- Ships `/usr/bin/thecore-host-user.sh`, which a Workspace's derived image runs to rename `vscode` to the host user (name, uid, gid, HOME; `docs/agents/devcontainer.md`)
- Ships the **Workspace template** at `/usr/share/thecore/workspace-template/` and its renderer `/usr/bin/thecore-workspace-render.sh <target> <name> <major>`, which writes a Workspace's generated files (always rewritten) and its Workspace-owned files (created once; `docs/agents/devcontainer.md`, "Workspace template"), and the **Workspace guide** source at `/usr/share/thecore/workspace-guide/`, rendered into `docs/guide/`; its rule pages are imported by the generated `CLAUDE.md`
- Ships **`thecore-workspace`** (`/usr/bin/thecore-workspace` → `/usr/share/thecore/workspace-tool/`), the Workspace tool, with the image's version in `/usr/share/thecore/workspace-tool/VERSION` (build arg `THECORE_IMAGE_VERSION`, which `bin/build-image` sets to the published tag's version; a local build writes `<major>.0.0.0-local`); `docs/agents/devcontainer.md`, "thecore-workspace"
- Configures `~/.bashrc` for whatever user it ends up as (no `chown`, no literal `vscode`):
  - `THECORE_APP_DIR`, the mounted app's folder (`thecore-app-dir.sh`: `/workspaces/app` or `/workspaces/project/backend`)
  - `APPBIN=$THECORE_APP_DIR/bin`
  - `COMPOSE_PROJECT_NAME=thecore_test`
  - `BUNDLE_APP_CONFIG=$THECORE_APP_DIR/.bundle`
  - Gems installed to `vendor/bundle` inside workspace
  - Prompt shows git branch + app version
- `WORKDIR /workspaces/project`
- Knows nothing of the VS Code extension: no bundled `thecore.vsix`, no version comparison

### `Dockerfile.deploy` (Production)
- From `gabrieletassoni/thecore-runtime:${THECORE_VERSION}`: no compiler, so app images build in two stages (`docker/Dockerfile`)
- Copies `docker/entrypoint*.sh`, `puma-workers.sh` and the worker healthcheck → `/bin/thecore_container/`
- `WORKDIR /app`
- Installs `bundler`, configures bundle path to `/app/vendor/bundle`, excludes `development` and `test` groups

---

## Production Stack (`docker/docker-compose.yml`)

Three services; PostgreSQL is the only state service (no Redis since stage 2 of thecore ADR 0017, ADR 0009):

| Service | Image | Role |
|---|---|---|
| `db` | `postgres:15` | PostgreSQL, data at `/root/persistence/$COMPOSE_PROJECT_NAME/db` |
| `backend` | `$IMAGE_TAG_BACKEND` | Rails app (entrypoint: migrate, seed, assets, Puma's size, `rails s`) |
| `worker` | `$IMAGE_TAG_BACKEND` | Solid Queue `bin/jobs` (waits for backend health before starting); healthy while its heartbeats are fresh (ADR 0008) |

`docker-compose.net.yml` adds nginx-proxy + Let's Encrypt for TLS termination.

### Required Runtime Environment Variables

| Variable | Purpose |
|---|---|
| `SECRET_KEY_BASE` | Rails secret key, from the Docker host's `secrets.env` (ADR 0004) |
| `APP_NAME` | Application name |
| `COMPOSE_PROJECT_NAME` | Volume namespacing |
| `BE_SUBDOMAIN`, `FE_SUBDOMAIN`, `BASE_DOMAIN` | Domain config |
| `IMAGE_TAG_BACKEND` | Docker image to deploy |
| `THECORE_RELEASE_CANDIDATE` | Set by `docker-deploy.sh`: N of an installed `X.Y.Z-rc.N`, else empty |

`SECRET_KEY_BASE` does not belong in the installation's `.env` file: `docker-deploy.sh` takes it from the Docker host's `/root/persistence/${COMPOSE_PROJECT_NAME}/secrets.env`, which `installation-secrets.sh` creates on the first deploy by adopting the key in use (the env file's, else the running backend's, else a new one). Set `SECRET_KEY_BASE_ROTATION=<token>` in the `.env` file to rotate it: the old key stays valid for JWTs as `SECRET_KEY_BASE_PREVIOUS` for 60 minutes (model_driven_api >= 3.13.0). See `docs/adr/0004-secret-key-base-lives-on-the-docker-host.md`.

Optional: `ADMIN_PASSWORD`, the first admin's password. If `ADMIN_PASSWORD` is unset or empty, the seed (thecore_auth_commons >= 3.6.2) creates the first admin, `admin@BASE_DOMAIN`, with a random password written to `/root/persistence/${COMPOSE_PROJECT_NAME}/storage/admin_initial_password` on the Docker host (mode `0600`, never logged; or `docker compose exec backend cat storage/admin_initial_password`). Change it after the first login and delete the file. The admin is created only on a database without one, so setting or changing `ADMIN_PASSWORD` later has no effect. Older backends fall back to the fixed `Change#1`, so keep setting it for them.

---

## CI/CD (`.github/workflows/main.yml`)

- **Triggers**: push to `release/3`, nightly (02:00 UTC), manual `workflow_dispatch`; only `release/3` is built
- **Concurrency**: cancels in-progress runs for the same ref
- **Secrets required**: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, and the acceptance App's `ACCEPTANCE_APP_ID`, `ACCEPTANCE_APP_PRIVATE_KEY`
- **Steps**:
  1. The release gate: the forge acceptance on the same commit; nothing below runs unless it is green
  2. Docker Hub login
  3. Checkout with submodules
  4. Docker Buildx setup
  5. `./bin/build` (builds all four images, runtime first, and pushes them as a candidate)
  6. The candidate's record and `:3-candidate`; the release tags and the GitHub Release are `promote.yml`'s, after GitLab's acceptance

---

## Branch Strategy

| Branch | Purpose |
|---|---|
| `main` | Stable mainline |
| `release/N` | Active dev for major version N (current: `release/3`) |
| Feature branches | Created from the active release branch |

### Creating a New Major Version

1. Merge `release/N` into `main`
2. `git checkout -b release/N+1`
3. Update `version` file
4. Follow "Creating a New Major Version" in `docs/agents/build-and-release.md`

---

## Agent Skills

Not vendored in this repo. Matt Pocock's skills come from the `mattpocock-skills` Claude Code plugin installed on the developer's **host** (`claude plugins install mattpocock-skills`), exposed in the devcontainer by the `~/.claude` bind mount; `.devcontainer/link-host-home.sh` and `.devcontainer/check-plugins.sh` run from `postCreateCommand`. `ask-matt` maps how the skills connect.

---

## Submodule

`submodules/thecore_code_extension/` — VS Code extension, tracked on branch `release/3`.

```bash
# Clone with submodules
git clone --recurse-submodules <repo-url>

# Update to latest
git submodule update --remote submodules/thecore_code_extension
```

---

## What NOT to Change

- `version` file — only change when creating a new major release branch
- `scripts/` contents — deployed globally into all Thecore environments
- `docker/docker-compose.yml` / `docker-compose.net.yml` — deployed directly to production servers
- No application code belongs here — this is infrastructure only
