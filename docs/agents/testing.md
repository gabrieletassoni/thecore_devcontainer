# Testing

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (how to run the bash test suites, one line per suite). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

### Testing

Each file under `test/` is a standalone bash suite; CI doesn't run them (except `ci-versions-drift.sh`, in `.github/workflows/ci-versions.yml`), so run them by hand before pushing. Only `heal-stale-containers.sh`, `debian-copyright-kept.sh`, `image-stale-gems.sh`, `host-identity.sh` (its image part) and `workspace.sh` (with the devcontainer CLI) need a running docker daemon (`docker-build-context.sh` and `image-sbom.sh` use one for their last part when available, `DOCKER="sudo docker"`); `worker-jobs.sh` needs a PostgreSQL server:

```bash
bash test/build-image.sh            # bin/build-image tagging, build-arg, push, hooks (docker mocked)
bash test/deploy-env-passthrough.sh # customer .env reaches backend/worker (needs the docker compose CLI)
bash test/deploy-limits.sh         # optional mem_limit/cpus, backend and worker pools, WEB_CONCURRENCY from the env file (needs the docker compose CLI; COMPOSE=<binary> tries another version) (#61)
bash test/memory-budget.sh         # the host's memory check before compose up: fits, full, containers without a limit, failures never stop the deploy (docker mocked) (#62)
bash test/puma-workers.sh          # Puma workers and pool worked out by the entrypoint, on faked cgroup files (#60)
bash test/deploy-image-prune.sh    # docker-deploy.sh prunes only dangling images after each compose up, never containers of a concurrent deploy (#34)
bash test/installation-secrets.sh   # host secrets.env: adopt, rotate, expire (docker mocked)
bash test/labs-admin-credentials.sh # Labs admin password in GitLab variables, docker-deploy.sh calls it on TARGETENV=dev only (curl and ssh mocked)
bash test/version-pins.sh           # Ruby patch pinned in Dockerfile.common, Rails >= 8.1.4.1, < 8.2 in Dockerfile.dev
bash test/ci-versions-drift.sh     # bin/check-ci-versions on fixture trees: postgres image (deploy compose, the Workspace template's `db`: drifting, from a variable or missing) / Ruby / Trivy (workflow `version:`, `aquasec/trivy` digest) drift from versions.yml fails naming both, unpinned services ignored, no Trivy check while the line pins none, `ATOM_CI_VERSIONS_FILE` read like `--versions` (CI runs it too)
bash test/docker-build-context.sh  # docker-build.sh: default .dockerignore only when the project has none, forbidden-path check blocks the push (docker mocked; then a real fixture build, skipped without a daemon)
bash test/image-stale-gems.sh      # docker/Dockerfile: a gem version left in vendor/bundle that the lock does not select is not in the image, the selected one loads (real build on gabrieletassoni/thecore:3; needs docker and rubygems.org, ~10s) (#65)
bash test/image-sbom.sh           # docker-build.sh after the push: CycloneDX 1.7 image SBOM + .sha256 of the pushed tag and Trivy scan of the digest it records, Trivy = the line's digest pin (env, `ATOM_CI_VERSIONS_FILE` or `ATOM_CI_VERSIONS_URL`), no SBOM fails, scan never fails, password never on a command line (docker mocked; then a real build pushed to a throwaway registry:2 scanned by the real Trivy, skipped without a daemon; DOCKER="sudo docker")
bash test/security-scan.sh         # build runs nightly; Trivy fail gate only after it, reads .trivyignore.yaml (entries scoped by paths, expire, say why)
bash test/worker-jobs.sh            # worker runs bin/jobs; healthcheck on Solid Queue heartbeats against a real PostgreSQL (WORKER_JOBS_TEST_PG, default db:5432; needs ruby + pg gem), compose stop_grace_period (ADR 0008), entrypoints mask DATABASE_URL's password
bash test/state-services.sh        # deploy stack is db, backend, worker: no cache, no Redis, no REDIS_URL, also as `docker compose config` merges it; no file names the old cache server (ADR 0009)
bash test/thecore-app-dir.sh        # scripts/thecore-app-dir.sh finds the app under /workspaces/app or /workspaces/project/backend; .bashrc hardcodes neither
bash test/host-identity.sh          # .devcontainer/host-identity.sh writes HOST_USER/UID/GID/HOME to .env, keeps other lines, empty with a warning on Windows, exits 0; .bashrc has no chown and no vscode user; then real builds of derived images (test/fixtures/host-identity/Dockerfile) with the host's identity, 501/20 with /Users/<name>, empty values (stays vscode) and a uid clash (fails naming both): whoami/id/HOME, host owner of a file in a same-path bind mount, bash -i with no error and no chown, passwordless sudo, docker group; the plain dev image still runs as vscode (builds Dockerfile.dev, ~5 min; DEV_IMAGE=<tag> reuses one; skipped without a daemon) (#80)
bash test/workspace.sh             # Workspace template end to end: the dev image's renderer (refuses bad args, asks nothing) writes the layout, .devcontainer/, CLAUDE.md, the .gitignore block and the owned stubs into a temp folder; fixture submodules under apps/ and atoms/; `devcontainer up` with a throwaway host HOME: host user/uid/gid/HOME, Workspace at the host path, created file owned by the host user, host logins mounted (~/.ssh read-only); Postgres without password on the template's major, locks 1024 / connections 300, no host port, PGHOST/PGUSER and no DATABASE_URL in app; thecore-workspace-db.sh create/reset/drop for two Rails fixture apps (dash → underscore) and an ATOM dummy, their tests on `_test` never `_dev`, parallel tests on `_test_N`, a worktree's own databases dropped by prune, refused at the umbrella root (bundles pg from rubygems.org); re-render rewrites generated files, keeps .devcontainer/.env, owned files and own .gitignore lines, is idempotent (builds Dockerfile.dev, DEV_IMAGE=<tag> reuses one; DEVCONTAINER=<cmd>, default `npx -y @devcontainers/cli@0`; skipped without a daemon) (#82)
bash test/thecore-motd.sh           # scripts/thecore-motd.sh finds the scaffold marker under /workspaces/app and /workspaces/project/backend
bash test/gem-compile.sh            # scripts/gem-compile.sh pushes the built gem to rubygems.org or to GITLAB_GEM_REPO_TARGET (gem mocked)
bash test/debian-copyright-kept.sh  # Dockerfile.common's doc cleanup keeps every /usr/share/doc/*/copyright (OS licences for SBOM and Trivy), drops other docs and man, on a minimal debian:bookworm layer (needs docker; DOCKER="sudo docker") (#28)
bash test/heal-stale-containers.sh  # .devcontainer/heal-stale-containers.sh against real compose projects named heal-test-* (needs docker, ~5s)
bash test/docker-socket-gid.sh      # .devcontainer/docker-socket-gid.sh writes the socket's gid to .env, compose's group_add picks it up or falls back to 996 (needs the docker compose CLI)
```
