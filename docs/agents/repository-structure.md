# Repository structure

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (the images, annotated file tree, entrypoint note). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

## Images

Four images are produced, built in this order:
| Image | Docker Hub Tag | Purpose |
|---|---|---|
| `Dockerfile.runtime` | `gabrieletassoni/thecore-runtime` | Slim runtime base (`ruby:<patch>-slim-bookworm`): only what a running app needs, no compiler, `-dev` package, git, ssh, sudo, Docker CLI or editor |
| `Dockerfile.common` | `gabrieletassoni/thecore-common` | Full base (`ruby:<patch>-bookworm`, same patch): build, CI and development; the runtime base's contents plus the toolchain, git, ssh, rsync, sudo and the Docker CLI with buildx and compose (no engine), no dev conveniences |
| `Dockerfile.dev` | `gabrieletassoni/vscode-devcontainers-thecore` | Dev and CI job image on `thecore-common`: global rake/Rails/foreman/rufo/thecore_generators, `vscode` in sudo and docker, the rename script and the Workspace template |
| `Dockerfile.deploy` | `gabrieletassoni/thecore` | Production image, on `thecore-runtime`; app images build their gems on `thecore-common` and copy them onto it (two-stage `docker/Dockerfile`) |

## Repository Structure

```
thecore_devcontainer/
├── bin/                    # Build orchestration scripts
│   ├── check-ci-versions   # CI: fails when compose images (the Workspace template's db included), GitLab CI files' images (forge-acceptance/gitlab-ci.yml) / both bases' Ruby (Dockerfile.common, Dockerfile.runtime) / the workflows' Trivy drift from the ATOM CI line's ci/versions.yml
│   ├── check-workspace-guide # CI (blocking): the Workspace guide's consistency check: commands in the reference and CLAUDE.md, rule imports, by-hand pages, links (spec #77)
│   ├── build               # Main entry point: runs the four builds in order (runtime, common, dev, deploy)
│   ├── build-runtime       # Delegates to build-image (thecore-runtime)
│   ├── build-image         # Deep module: owns tagging, DOCKERUSER, build-arg, push
│   ├── build-common        # Delegates to build-image (thecore-common)
│   ├── build-for-dev       # Delegates to build-image (dev image + published-gem hook)
│   ├── build-for-deploy    # Delegates to build-image (thecore deploy image)
│   ├── forge-acceptance    # Nightly forge acceptance: throwaway repos on a real forge, their first run green, deleted (#93, #94); the flow is in forge-acceptance/
│   ├── image-release       # The release of the images: a build's record and candidate tags, its promotion to the release tags, clean-up, the search for an untested one (#119); the logic is in image-release/
│   ├── release-gate-summary # The red release gate's run summary: the commit's images not pushed, each red job and its step (#118)
│   ├── maintainer-setup    # The maintainer's one-time guided GitHub and registry setup of spec #101 (#102); the logic is in maintainer-setup/
│   ├── thecore-generators-gem # Builds an unpublished thecore_generators gem from a checkout into build/, for local builds of Dockerfile.dev (#92)
│   ├── hooks/
│   │   └── published-gem.sh      # Pre-build hook: no locally built thecore_generators gem in a published image (#92)
│   ├── version.sh          # Exports versioning variables (sourced by build-image, and by the workflows that need the version)
│   └── docker-push.sh      # Pushes the candidate tag, never a release one (sourced only by build-image)
├── docker/                 # Production runtime configs
│   ├── Dockerfile          # Default app Dockerfile (app-compile.sh fallback when the app has none): two stages, gems on thecore-common, app on thecore (#78); bundle clean drops old cached gems (#65)
│   ├── dockerignore.default  # Build context exclusions docker-build.sh uses when the app has no .dockerignore (#27)
│   ├── docker-compose.yml  # Production services: db, backend, worker
│   ├── docker-compose.net.yml  # Adds nginx-proxy + Let's Encrypt support
│   ├── docker-compose.build.yml
│   ├── installation-secrets.sh  # Keeps SECRET_KEY_BASE in the host's secrets.env (ADR 0004), run by docker-deploy.sh
│   ├── entrypoint.sh       # Rails startup: db:create, migrate, [seed]*, [assets]*, server
│   ├── puma-workers.sh     # Puma workers and pool from the container's limits (ADR 0011), sourced by entrypoint.sh
│   ├── memory-budget.sh    # Warns when the limits exceed the host's memory, run by docker-deploy.sh
│   ├── remove-superseded-rcs.sh  # Removes the rcs the installed tag supersedes from the Docker host, run by docker-deploy.sh (#142)
│   ├── entrypoint-jobs.sh  # Worker startup: exec bundle exec bin/jobs (Solid Queue)
│   ├── entrypoint-sidekiq.sh  # Old name, execs entrypoint-jobs.sh (hand-written installer composes)
│   └── healthcheck-jobs.{sh,rb}  # Worker healthcheck on this container's Solid Queue heartbeats (ADR 0008)
├── scripts/                # Utility scripts copied into images at /usr/bin/
│   ├── app-compile.sh      # Builds application Docker image
│   ├── image-tag.sh        # The app image's tag, from the pipeline (THECORE_IMAGE_TAG) or the version file; sourced by app-compile.sh and docker-deploy.sh (#142)
│   ├── docker-build.sh     # Docker build wrapper (default .dockerignore, forbidden-path check, image SBOM + scan)
│   ├── image-forbidden-paths.sh # fails on vendor/external, vendor/submodules, .env* in an image
│   ├── image-sbom.sh       # image SBOM (blocking) + Trivy scan (never blocking) of the pushed image (#26)
│   ├── docker-deploy.sh    # Deploys to remote Docker hosts via SSH (DRY_RUN=1 supported)
│   ├── gem-compile.sh      # Builds and pushes Ruby gems
│   ├── thecore-host-user.sh # Renames vscode to the host user (name, uid, gid, HOME) in a Workspace's derived image; Dockerfile.dev also copies it, so the dev image has it even on an older base (#74)
│   ├── thecore-workspace-render.sh # Renders workspace-template/ into a Workspace: generated parts rewritten, owned parts created once (spec #75)
│   ├── thecore-workspace-db.sh # create|drop|reset|prune an app's, ATOM's or worktree's <base>_dev/_test databases on the Workspace's Postgres (spec #75)
│   ├── thecore-linked-prompt.sh # ` linked` in the dev image's prompt inside an app linked to local ATOMs (#89)
│   └── thecore-app-dir.sh  # Prints the mounted app's folder (/workspaces/app or /workspaces/project/backend); used by ~/.bashrc (Dockerfile.dev)
├── os/                     # APT/dpkg config copied into images
│   ├── 02nocache           # Disables APT caching
│   └── 01_nodoc            # Skips doc installation via dpkg, keeps copyright files
├── submodules/
│   └── thecore_code_extension/  # VS Code extension (git submodule, branch release/3)
├── .devcontainer/          # VS Code devcontainer configuration
│   ├── Dockerfile          # Docker-in-Docker setup for VS Code
│   ├── devcontainer.json
│   ├── link-host-home.sh   # postCreateCommand: /home/<host-user> -> $HOME, so the host's Claude Code plugin paths resolve
│   ├── check-plugins.sh    # postCreateCommand: warns if the mattpocock-skills plugin isn't installed on the host
│   ├── heal-stale-containers.sh  # initializeCommand, on the host: removes the project's containers left on a deleted network (ADR 0005); canonical copy of the one every Thecore app carries
│   ├── docker-socket-gid.sh      # initializeCommand, on the host: writes the docker.sock gid to .devcontainer/.env for compose's group_add (ADR 0006); canonical copy; not in Workspaces (docker-outside-of-docker feature)
│   ├── host-identity.sh          # initializeCommand of a Workspace devcontainer, on the host: writes HOST_USER/UID/GID/HOME to .devcontainer/.env (#74); canonical copy
│   └── library-scripts/
├── workspace-template/     # The single Workspace template (dev image: /usr/share/thecore/workspace-template/); README says how to add files
│   ├── generated/          # always rewritten: .devcontainer/ (replaced whole, .env kept: derived Dockerfile installing WORKSPACE.packages, compose with db and the system-tests profile, features locked in devcontainer-lock.json, ldap-users.ldif, whose random passwords test-credentials.sh writes to .env), CLAUDE.md (imports WORKSPACE.md and the rule pages)
│   ├── owned/              # created once: WORKSPACE.md, WORKSPACE.compose.yml, WORKSPACE.packages, GLOSSARY.md, docs/adr/, layout folders
│   ├── rails/database.yml  # not rendered: the standard database.yml of host apps and ATOM dummies (names from the folder)
│   └── gitignore.block     # the managed block of the Workspace's .gitignore
├── workspace-tool/         # thecore-workspace, the Workspace tool: Ruby, standard library only (dev image: /usr/share/thecore/workspace-tool/, /usr/bin/thecore-workspace; spec #76)
│   ├── bin/thecore-workspace
│   ├── lib/thecore_workspace/commands/  # one file per command; its `describe` is the command source of help, CLAUDE.md's command section and the guide's reference
│   └── .rubocop.yml        # rubocop for the tool (test/workspace-tool.sh runs it)
├── workspace-guide/        # The Workspace guide's source (dev image: /usr/share/thecore/workspace-guide/), rendered into a Workspace's docs/guide/ (replaced whole)
│   ├── README.md           # the guide's index: the task areas and the list of rule pages
│   ├── start/ daily-work/ creating/ releasing/ maintaining/  # task pages, each folder with its README.md index
│   ├── rules/              # the rule pages only, one per rule; the generated CLAUDE.md imports every one (#85)
│   ├── by-hand/            # one page per skill flow (<flow>.md), the same steps without AI
│   ├── annexes/            # preparing a machine: Docker in WSL, SSH keys, several GitHub accounts, the VS Code extension by hand
│   └── reference/README.md # the command reference, filled by the renderer with `thecore-workspace help --reference`
├── docs/adr/               # Architecture decision records (0001 nofile ulimits, 0002 customer .env, 0003 Ruby/Rails versions, 0004 SECRET_KEY_BASE on the host, 0005 heal containers left on a deleted network, 0006 docker socket gid from the host (superseded in Workspaces by the docker-outside-of-docker feature), 0007 cache runs Redis 7, superseded by 0008 worker runs Solid Queue, 0009 no cache: PostgreSQL is the only state service)
├── forge-acceptance/       # bin/forge-acceptance: the forge-neutral flow (acceptance.rb), what it needs of a forge (forge.rb), one class per forge (github.rb, gitlab.rb), and the pipeline a GitLab acceptance project includes (gitlab-ci.yml, #94)
├── image-release/          # bin/image-release: Docker Hub's API (registry.rb), candidates, their records and the promotion (release.rb)
├── maintainer-setup/       # bin/maintainer-setup: the steps, GitHub's App manifest flow, RubyGems' trusted publisher API (setup.rb)
├── test/                   # Shell test suites (see `docs/agents/testing.md`)
├── .github/workflows/main.yml  # CI: push to release/3, nightly, or manual trigger; pushes a candidate, only after the forge acceptance of the same commit (see `docs/agents/build-and-release.md`, "Release path")
├── .github/workflows/promote.yml # Moves the release tags to a candidate GitLab's acceptance passed, by digest (#119)
├── .github/workflows/ci-versions.yml # bin/check-ci-versions: compose images, Ruby and Trivy equal to the ATOM CI line's ci/versions.yml (atom-ci/v3)
├── .github/workflows/workspace-guide.yml # bin/check-workspace-guide (blocking): the Workspace guide, help and the CLAUDE.md template in step (spec #77)
├── .github/workflows/forge-acceptance.yml # Acceptance on GitHub: nightly, manual, and called by main.yml as the release gate (see `docs/agents/build-and-release.md`, "Nightly forge acceptance")
├── .github/workflows/trivy.yml # Trivy scan of the released images, after each promotion (see `docs/agents/security-scanning.md`)
├── .trivyignore.yaml       # CVEs the Trivy fail gate, run after each promotion, accepts, each with an expiry
├── Dockerfile.runtime      # Runtime base definition (slim)
├── Dockerfile.common       # Full base definition
├── Dockerfile.dev          # Dev image definition
├── Dockerfile.deploy       # Deploy image definition
├── .rubocop.yml            # RuboCop config (targets Ruby 2.5+)
├── version                 # Single line: current major version number (e.g. "3")
└── README.md
```

_All entrypoint steps (seed, asset clobber, asset precompile) run unconditionally on every start — convention over configuration._
