# Thecore Backend DevContainer

Builds and publishes Docker images that provide a standardized development and deployment environment for **Thecore**-based Ruby on Rails applications.

## Images

| Image | Docker Hub Tag | Purpose |
|---|---|---|
| `Dockerfile.runtime` | [`gabrieletassoni/thecore-runtime`](https://hub.docker.com/repository/docker/gabrieletassoni/thecore-runtime) | Slim runtime base: only what a running app needs, no compiler or dev tools |
| `Dockerfile.common` | [`gabrieletassoni/thecore-common`](https://hub.docker.com/repository/docker/gabrieletassoni/thecore-common) | Full base for build, CI and development: Ruby 3.3 (same patch), build tools, system libraries, shared scripts |
| `Dockerfile.dev` | [`gabrieletassoni/vscode-devcontainers-thecore`](https://hub.docker.com/repository/docker/gabrieletassoni/vscode-devcontainers-thecore) | Full dev environment: Docker CLI, Rails tools, `thecore-workspace` |
| `Dockerfile.deploy` | [`gabrieletassoni/thecore`](https://hub.docker.com/repository/docker/gabrieletassoni/thecore) | Production image on `thecore-runtime`: Rails server + Solid Queue worker |

Build order is always: **runtime → common → dev → deploy**.

App images build in two stages: gems on `thecore-common`, the app on `thecore` (`docker/Dockerfile`, the default `app-compile.sh` uses). An app with its own `Dockerfile` must build the same way: the deploy image has no compiler.

## Starting a Workspace

A Thecore Workspace (one folder holding host apps, ATOMs and companions, with one devcontainer) is created and maintained by `thecore-workspace`, which ships in the dev image. The first one needs only Docker: from the folder that will hold it, run the published dev image as yourself, with the folder mounted at its own path and your git identity for the first commit:

```bash
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" -e GIT_AUTHOR_NAME="$(git config user.name)" -e GIT_AUTHOR_EMAIL="$(git config user.email)" gabrieletassoni/vscode-devcontainers-thecore:3 thecore-workspace new my-workspace
```

It creates `my-workspace/` as a git repo on `release/3` with the generated devcontainer, `CLAUDE.md` and layout and a version stamp, and commits them. Then open it in VS Code and reopen it in its container: from there on run `thecore-workspace` inside the devcontainer (`thecore-workspace help` lists the commands). The whole path, from what to install to daily work, is in the [Workspace guide](workspace-guide/start/README.md), which every Workspace also has in its `docs/guide/`.

## Building

```bash
# Build all four images (on this machine: CI pushes, see CI/CD below)
./bin/build

# Build individual images
./bin/build-runtime      # thecore-runtime
./bin/build-common       # thecore-common
./bin/build-for-dev      # dev image
./bin/build-for-deploy   # deploy image

# Another Docker Hub username in the tags (default: gabrieletassoni)
DOCKERUSER=myorg ./bin/build
```

All four entry points delegate to `bin/build-image`, which owns tagging, versioning, and push mechanics.

## Versioning

Format: `MAJOR.YEAR.MONTH.DAY` (e.g. `3.2026.6.9`). The `MAJOR` component is read from the `version` file. Each released image is tagged `:latest`, `:MAJOR`, and `:MAJOR.YEAR.MONTH.DAY`.

## Production Environment Variables

The entrypoint always runs `db:create`, `db:migrate`, `thecore:db:seed`, `assets:clobber`, `assets:precompile`, sizes Puma from the container's limits, then `rails s` — convention over configuration.

Required variables: `SECRET_KEY_BASE` (from the Docker host, see below), `APP_NAME`, `COMPOSE_PROJECT_NAME`, `IMAGE_TAG_BACKEND`, `BE_SUBDOMAIN`, `FE_SUBDOMAIN`, `BASE_DOMAIN`.

`SECRET_KEY_BASE` does not belong in the installation's `.env` file: `docker-deploy.sh` takes it from the Docker host's `/root/persistence/${COMPOSE_PROJECT_NAME}/secrets.env`, which `installation-secrets.sh` creates on the first deploy by adopting the key in use (the env file's, else the running backend's, else a new one). Set `SECRET_KEY_BASE_ROTATION=<token>` in the `.env` file to rotate it: the old key stays valid for JWTs as `SECRET_KEY_BASE_PREVIOUS` for 60 minutes (model_driven_api >= 3.13.0). See `docs/adr/0004-secret-key-base-lives-on-the-docker-host.md`.

Optional: `ADMIN_PASSWORD`, the first admin's password. If `ADMIN_PASSWORD` is unset or empty, the seed (thecore_auth_commons >= 3.6.2) creates the first admin, `admin@BASE_DOMAIN`, with a random password written to `/root/persistence/${COMPOSE_PROJECT_NAME}/storage/admin_initial_password` on the Docker host (mode `0600`, never logged; or `docker compose exec backend cat storage/admin_initial_password`). Change it after the first login and delete the file. The admin is created only on a database without one, so setting or changing `ADMIN_PASSWORD` later has no effect. Older backends fall back to the fixed `Change#1`, so keep setting it for them.

Optional: memory and CPU limits per service, Puma workers and connection pools (`BACKEND_MEM_LIMIT`, `BACKEND_CPUS`, `WEB_CONCURRENCY`, …): table in `docs/agents/production-and-deploy.md`, "Limits, Puma workers and connection pools".

## Ruby and Rails versions

The images don't float to whatever is current at build time: `Dockerfile.common` names the full Ruby patch (`FROM ruby:3.3.14-bookworm`, equal to the apps' `.ruby-version`) and `Dockerfile.dev` installs Rails `~> 8.1.4, >= 8.1.4.1` (8.1.4.1 or a later 8.1.x, never 8.2). Raise them by hand when the apps move. See `docs/adr/0003-ruby-and-rails-versions-pinned.md`.

## Tests

```bash
bash test/build-image.sh
bash test/deploy-env-passthrough.sh
bash test/version-pins.sh
bash test/state-services.sh
```

No docker daemon needed. CI doesn't run them: run them before pushing.

## Creating a New Major Version

1. Merge the current release branch into `main` (expect merge conflicts)
2. `git checkout -b release/4`
3. Update the `version` file: change `3` to `4`
4. Follow "Creating a New Major Version" in `docs/agents/build-and-release.md`

## CI/CD

GitHub Actions (`.github/workflows/main.yml`) triggers on push to `release/3`, nightly (02:00 UTC), or manually, and pushes the images as a candidate. Once the acceptance on GitLab has passed on it, `.github/workflows/promote.yml` moves the release tags to the same digests. See `docs/agents/build-and-release.md`, "Release path".
