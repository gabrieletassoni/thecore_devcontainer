# Build and release

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (versioning, building images, major versions, CI/CD, build pipeline, Docker images, Ruby/Rails pins, submodules). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

## Versioning Scheme

Version format: `MAJOR.YEAR.MONTH.DAY`

- `MAJOR` is read from the `version` file (currently `3`)
- `MINOR`, `PATCH`, `BUILD` are derived from the current date at build time
- Example: `3.2026.3.22`

This is computed in `bin/version.sh` and exported as `$DOCKERVERSION`. Each image is tagged with `:latest`, `:MAJOR`, and `:MAJOR.YEAR.MONTH.DAY`.

## Development Workflows

### Building Images Locally

```bash
# Prerequisite: docker login
docker login

# Build and push all four images (runtime, common, dev, deploy, in this order)
./bin/build

# Build individual images
./bin/build-runtime      # thecore-runtime
./bin/build-common       # thecore-common
./bin/build-for-dev      # vscode-devcontainers-thecore
./bin/build-for-deploy   # thecore

# Override Docker Hub username (default: gabrieletassoni)
DOCKERUSER=myorg ./bin/build
```

All four entry points delegate to `bin/build-image IMAGE_NAME DOCKERFILE [PRE_BUILD_HOOK]`, which owns tagging (`:latest`, `:MAJOR`, `:DOCKERVERSION`), `DOCKERUSER`, and push mechanics. The dev image's pre-build hook `bin/hooks/published-gem.sh` removes a locally built thecore_generators gem from `build/`. The extension itself is not packaged or bundled in the image any more: it comes from the extension stores (#79).

### Creating a New Major Version

1. Merge the current release branch into `main` (expect merge conflicts)
2. Create a new branch: `git checkout -b release/4`
3. Update the `version` file: change `3` to `4`
4. Make any other necessary changes for the new version
5. Run `./bin/build` to build and push

### CI/CD

GitHub Actions (`.github/workflows/main.yml`) runs:
- **Trigger**: Push to `release/3`, every night at 02:00 UTC (so the Trivy gate scans images with the latest Debian security fixes), or manually via `workflow_dispatch`
- **Required secrets**: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, and the acceptance App's `ACCEPTANCE_APP_ID`, `ACCEPTANCE_APP_PRIVATE_KEY` (the release gate below)
- **Jobs**: `Forge acceptance` (the release gate) → `build-and-push-to-docker-hub`: Docker login → checkout with submodules → `./bin/build` → GitHub Release creation; `Not pushed` only when the gate is red

### Release gate

The images are released only through the gate (#118): on every run of `main.yml` (push to `release/3`, the 02:00 night, a manual run) the job `Forge acceptance` calls `forge-acceptance.yml` (`workflow_call`) on the same commit, and `build-and-push-to-docker-hub` `needs` it, so nothing is built, pushed or released unless that acceptance is green. A red night is therefore no reason to hold anything back by hand: push the fix, and its own run releases it as soon as it passes. There is no input, flag or condition that skips the gate, and none may be added; a flaky acceptance step blocks a release until the run is rerun, and is fixed as a bug (#113).

- **Red gate**: the images stay as they were, and the job `Not pushed` (`actions: read` only) writes in the run's summary that the commit's images were not pushed, with each red job and the step it failed or stopped in (`bin/release-gate-summary`, reading the run attempt's jobs from the API); the acceptance's own summary, when it wrote one, is in the same page. A gated run does not open the red-night issue: GitHub's failed-run mail and the run are where a red gate shows.
- **Permissions and secrets**: the workflow grants `contents: read`; the calling job grants `contents: read` and `issues: write` (a called job may not ask for more than its caller gives, and the acceptance's `report` job declares `issues: write`, though it runs only for the nightly: `github.workflow_ref` in a called workflow is the caller's); `build-and-push-to-docker-hub` alone has `contents: write`, for the GitHub Release. The two App secrets are passed by name, not `inherit`, and are optional in `workflow_call`, so a missing one is named by `Check the token` as in a night.
- **Concurrency**: `forge-acceptance.yml`'s group `forge-acceptance` (`cancel-in-progress: false`) holds for the called run too: the gate waits for a night in progress and the other way round, one acceptance at a time in `thecore-acceptance`. GitHub keeps one waiting run per group, so a third one arriving cancels the waiting one (a cancelled gate pushes nothing; rerun it). The group must never be `main.yml`'s own (`${{ github.workflow }}-${{ github.ref }}`, which a called workflow evaluates as the caller's): the same group deadlocks the called run.
- **Cost**: every release takes as long as the acceptance (often an hour) and its Actions minutes.
- **GitLab acceptance**: it tests each build as a candidate image ("Candidates and promotion" below).
- `test/release-gate.sh` checks the declarations (every job that pushes or releases needs the acceptance, none runs anyway, no input, the secrets, permissions and concurrency above) and the summary script; the acceptance runs it after its own suite.

### Candidates and promotion

`main.yml` also pushes each build as a candidate (#119): `:3-candidate-<run id>-<attempt>` on the four images, a record of it (version, commit, the four digests) as an artifact named after the dev image's digest, then `:3-candidate`, the latest one. The acceptance on the GitLab forge tests that digest and, green, starts `.github/workflows/promote.yml` with it: `bin/image-release promote` moves the release tags to exactly those digests, or refuses them (`bin/image-release`'s header).

`.github/workflows/trivy.yml` scans the published images after every successful build and fails the nightly run on findings; see `docs/agents/security-scanning.md`.

`.github/workflows/ci-versions.yml` (every push, PRs to `release/3`, nightly at 03:00 UTC, manual) runs `test/ci-versions-drift.sh` and then `bin/check-ci-versions`, which fetches `ci/versions.yml` from the ATOM CI line (`gabrieletassoni/thecore`, branch `atom-ci/v3`, ADR 0011 there) from raw.githubusercontent.com and fails, naming the file, service and both versions, when a compose service's literal image is one the line pins (`ATOM_CI_*_IMAGE`, matched by image name: today `ATOM_CI_POSTGRES_IMAGE` against `docker/docker-compose.yml`'s `db` and the Workspace template's `workspace-template/generated/.devcontainer/docker-compose.yml` `db`, which must also exist with a literal image, spec #75) with another tag, or when the `FROM ruby:<version>` of either base (`Dockerfile.common`, `Dockerfile.runtime`) differs from `ATOM_CI_RUBY_VERSION`. The images and services of a GitLab CI file (`*gitlab-ci.yml`, today `forge-acceptance/gitlab-ci.yml`'s Postgres) follow the same rule. Services the line doesn't pin (port-forward, selenium, ldap, `${VARIABLE}` images) are ignored. Once the line pins Trivy (`ATOM_CI_TRIVY_VERSION`, `ATOM_CI_TRIVY_IMAGE` by digest, thecore#52), every workflow step that installs Trivy (`aquasecurity/trivy-action` or `setup-trivy` without `skip-setup-trivy: true`, today `.github/workflows/trivy.yml`) must set `version: v<that version>` (the action installs Trivy by release, so a version, not a digest, is what can be held there), and a compose service on an `aquasec/trivy` image must be `ATOM_CI_TRIVY_IMAGE`, digest included (the same rule as every `ATOM_CI_*_IMAGE`); a line without the Trivy keys leaves Trivy unchecked. `scripts/image-sbom.sh` has no copy to check: it reads `ATOM_CI_TRIVY_IMAGE` from the line itself and refuses one without a digest. A bump on the line therefore turns this red until the same bump lands here. `ATOM_CI_VERSIONS_URL` overrides the source; `--versions FILE` (or `ATOM_CI_VERSIONS_FILE`) reads a local copy. `scripts/image-sbom.sh` reads the line's versions through the same two variables.

### Nightly forge acceptance

`.github/workflows/forge-acceptance.yml` (nightly at 04:30 UTC, manual, and called by `main.yml` as the release gate above; never on pull request; spec #76, #93, #101, #118) proves on real GitHub that `thecore-workspace` creates working repos. It runs `test/forge-acceptance.sh` and `test/release-gate.sh`, builds thecore-common and the dev image from the commit (never pushed), mints a token of the acceptance App and checks it, then, in a container of that image with the Workspace's Postgres and the runner's `gh`, runs `bin/forge-acceptance run`: `new`, `add-app --new` and `add-atom --new --public` into throwaway public repos of the organisation `thecore-acceptance`, waits up to 45 minutes for the app's and the ATOM's first run (the umbrella has no CI), and deletes the repos, also on failure. An `always()` step mints a second token and runs `cleanup` again, for a killed run or one that outlived its first token, and every run starts by deleting leftovers older than a day.

- **Identity**: the GitHub App `thecore-acceptance-nightly` (created by `bin/maintainer-setup`, below), installed only on `thecore-acceptance`, on all its repositories; that organisation holds nothing but throwaway repos, so neither a leak nor a bug can reach a real one. Permissions: administration, contents and workflows write, actions and metadata read: enough for everything the tool sets on a new repo (repo creation in the organisation, default branch, rulesets, secret scanning and push protection, pushing workflow files) and for reading the runs and deleting the repos. A setting the tool adds later that the App may not do is fixed by adding that permission to the App (the maintainer approves the change on the installation), never by another kind of token. Any other automation gets its own App.
- **Tokens**: `actions/create-github-app-token` (pinned by commit) mints an installation token for `thecore-acceptance` from the Actions secrets `ACCEPTANCE_APP_ID` (passed as `client-id`, which takes the App id too) and `ACCEPTANCE_APP_PRIVATE_KEY`, just before the run, since it lasts an hour; a second one, `permission-administration: write` only, for the final cleanup. `bin/forge-acceptance check --credential missing|refused|minted` (step `Check the token`) is red, naming the secrets, when one is empty or GitHub refused the credential (wrong key, App not installed on the organisation), when the token is not an App installation token, or when it reaches a repo outside the organisation (`GET /installation/repositories`). It never asks GitHub "which user am I": an App is no user, so the GitHub adapter lists `orgs/<owner>/repos` and `thecore-workspace` treats a token GitHub refuses `GET /user` as an organisation's only. The issue is written with the workflow's own `GITHUB_TOKEN` (`issues: write`, only in the `report` job).
- **Names**: `ws-acceptance-r<run id>a<attempt>`, the same with `-app`, and `ws_acceptance_r<run id>a<attempt>_atom` (the tool turns an ATOM's `-` into `_`). The script deletes only a name that matches that whole shape (`Names::THROWAWAY`), under that owner, even though the App reaches nothing else.
- **Public repos**: GitHub's free plan has no rulesets on private repos, so `--public`. A public ATOM's first push is also a release moment: the line's `Publish + Tag` job runs after every other job is green and, with no API key, stops at `Get a RubyGems credential`: the throwaway gem has no trusted publisher on RubyGems (and must never get one, nor an API key: the gem would be published). An ATOM generated before the trusted path still passes a key, and stops at `Publish the gem`. One of those two steps failing alone in that job is the one red accepted; any other red job is a failure. The names are the line's (`atom-ci.yml`): move `GitHub::PUBLISH_JOB`/`EXPECTED_STEPS` in `forge-acceptance/github.rb` with them.
- **A red night** (failed, cancelled or timed out; nightly and manual runs only, not the gate's) opens the issue "Nightly forge acceptance is red", labelled `needs-triage`, or comments on it while it is open. The repos are gone, so the end of each red job's log is in the run's log.

The flow is forge-neutral: `bin/forge-acceptance` (commands `run`, `cleanup`, `report`) and `forge-acceptance/acceptance.rb` hold it, `forge-acceptance/forge.rb` is what it needs of a forge (`repos`, `delete`, `runs`, `open_issue`, `create_issue`, `comment_issue`), `forge-acceptance/github.rb` and `gitlab.rb` are the forges'. Another forge is a class next to them, registered in `FORGES`, and a CI job in the dev image, with the same container setup as the workflow's.

**On a GitLab forge** (#94) the same runs as a scheduled pipeline of an acceptance project in a sandbox group. That forge is private: where it is stands only in the Workspace's private tracker, never here. This repository holds the whole pipeline, `forge-acceptance/gitlab-ci.yml`, which the acceptance project includes by URL from `release/3`; its header lists what the forge must hold (the token, the dry-run variable, the runners).

- **Image**: the published dev image (`:3`, the latest `release/3`), not one built from a commit, so no privileged runner. It has no `glab`: the job downloads the release pinned by version and sha256 in the template, and turns its telemetry off. The script itself is fetched from `ACCEPTANCE_REF` (`release/3`).
- **Private ATOM, nothing published**: the projects are private, so `add-atom --new` needs a gem server in `WORKSPACE.md`: the script writes `https://gems.example.invalid`, which never resolves. The group's variable `ATOM_CI_PUBLISH_DRY_RUN` makes the line's publish job do everything but the gem push, so the ATOM's first pipeline must be green with no exception; without the variable the night is red on `atom-ci-publish`.
- **Token**: an Owner token of the sandbox group, in a masked and protected variable of the acceptance project only: on the group, the throwaway projects would inherit it. Nothing but the acceptance project may live in that group.
- **Deletion**: where GitLab delays it, a second call removes the project at once; where the instance forbids that, the project stays marked and GitLab removes it later, which the log says and is not red.
- **Two runner slots at least**: the job waits for the pipelines it causes, so with one it only times out.
- A red night opens or comments on the same one issue, in the acceptance project. `test/forge-acceptance.sh` runs the template's scripts against the fake `glab`.

### Maintainer setup

`bin/maintainer-setup` (#102, spec #101) is the maintainer's one-time, guided setup for publishing and testing on GitHub without stored tokens: run on the computer whose browser is signed in, with `gh` logged in as `gabrieletassoni`. Standard library Ruby, logic in `maintainer-setup/setup.rb`; `--help` lists its steps. It does through the APIs whatever has one, opens the page with every value given for the rest, and checks each step at once:

1. the organisation `thecore-acceptance` (no API creates one: the maintainer does; the membership API confirms they own it);
2. the acceptance's GitHub App `thecore-acceptance-nightly`, created from a prefilled manifest (`public: false`, so it installs only on the organisation that owns it; permissions administration, contents and workflows write, actions and metadata read, no webhook, no event). GitHub sends the browser back to a server on `127.0.0.1` with a one-time code; the conversion's id and private key go straight to `gh secret set` (standard input) as `ACCEPTANCE_APP_ID` and `ACCEPTANCE_APP_PRIVATE_KEY` of this repo. After the installation (all repositories, checked through the organisation's installations) it mints an installation token with the key still in memory, lists the organisation's repos with it and revokes it;
3. the RubyGems trusted publisher of each ATOM gem (`MaintainerSetup::GEMS`: every caller of the line's `atom-ci.yml` that publishes to RubyGems), through `POST /api/v1/gems/<gem>/trusted_publishers` with a key the maintainer creates with the scope "Configure trusted publishers" only, expiring the next day (read without echo, kept in memory, an MFA one-time code asked when RubyGems wants one): repository `gabrieletassoni/<gem>`, workflow file `atom-ci.yml`, workflow repository `gabrieletassoni/thecore`, no environment. Each is read back and compared;
4. the extension's Open VSX trusted publisher and 5. its Marketplace trusted publishing policy (repository `gabrieletassoni/thecore_code_extension`, workflow `main.yml`, no environment): no API, so the maintainer confirms them and the release of #110 proves them.

A step already done is skipped: the organisation, the stored secrets and the installation are read from GitHub; what cannot be read back without a credential (the gems' check, the two confirmations) is kept in `~/.local/state/thecore/maintainer-setup.json`, which never holds a secret. Without the key in memory, a later run cannot repeat the token check: the nightly does. A new ATOM gem published to RubyGems is added to `GEMS`. `test/maintainer-setup.sh` drives it against stand-ins for GitHub, RubyGems and the browser.

### Ruby and Rails versions

`Dockerfile.common` starts from `ruby:<full patch>-bookworm` and `Dockerfile.runtime` from `ruby:<the same patch>-slim-bookworm`, kept equal to the host apps' `.ruby-version` (`test/version-pins.sh` checks both and that they agree); both bases pin RubyGems and Bundler to 4.0.20, so a bundle built on one runs on the other; `Dockerfile.dev` installs `rails -v '~> 8.1.4' -v '>= 8.1.4.1'`, a minimum 8.1 patch (its own `gem install`: RubyGems refuses `--version` with several gem names). When an app moves its `.ruby-version`, or a new Rails 8.1 security release comes out, raise them here and push `release/3`, so CI publishes images that carry it (`docs/adr/0003-ruby-and-rails-versions-pinned.md`). The Ruby patch must also equal the ATOM CI line's `ATOM_CI_RUBY_VERSION` (`bin/check-ci-versions`, CI/CD above): bump the line and this repository together.

### Build Pipeline

The four entry points (`build-runtime`, `build-common`, `build-for-dev`, `build-for-deploy`) are thin callers — one line each; `bin/build` runs them in that order, in the same workflow run and with the same tags:

```bash
bin/build-image IMAGE_NAME DOCKERFILE [PRE_BUILD_HOOK]
```

`bin/build-image` owns:
- `DOCKERUSER` (default: `gabrieletassoni`, override via env)
- Three-tag strategy: `:latest`, `:MAJOR`, `:DOCKERVERSION`
- `--build-arg THECORE_VERSION="${MAJOR}"` injection
- Sourcing `bin/version.sh` and `bin/docker-push.sh` (no other build script does; `main.yml` and `forge-acceptance.yml` source `bin/version.sh` for the version alone)
- Pre-build hook invocation (optional third argument, run as a subprocess)

Pre-build hooks live in `bin/hooks/`. Currently: `bin/hooks/published-gem.sh`, which removes a locally built thecore_generators gem from `build/` (below).

### Docker Images

- `Dockerfile.dev` builds **on top of** `thecore-common` (not from scratch)
- `thecore-common` is the full base: everything `thecore-runtime` has, plus the full Ruby image's toolchain and headers, `build-essential`, git, openssh-client, rsync, sudo, wget, unzip, gnupg, procps and the Docker CLI with the buildx and compose plugins from Docker's apt repository: no Docker engine, no containerd (#79). The dev image adds only the global gems (rake, the pinned Rails, foreman, rufo, thecore_generators and the rubocop pair it names; `/usr/local/bundle` 1777 in the same layer), the `docker` group, `vscode` and the Workspace pieces. It is the ATOM CI line's job image, and CI never runs devcontainer features, so whatever a job needs lives in `thecore-common`. Developer conveniences (lsof, htop, strace, net-tools, psmisc, ncdu, nano, vim-tiny, less, dialog, man-db, jq, zip, iproute2) are in no image: a Workspace devcontainer gets them from the `common-utils` and `apt-packages` features (spec #75). None of the packages the research marked "drop" is in any image (`test/images.sh` checks all of it)
- `Dockerfile.deploy` builds on top of the slim `thecore-runtime`: it has no compiler, so app images build in two stages. `docker/Dockerfile` (the default of `app-compile.sh`) runs `bundle install` and `bundle clean` on `thecore-common` with the deploy image's bundle settings (path `/app/vendor/bundle`, `without development test`, `build.nokogiri --use-system-libraries`) and the `bundle_env` secret mount, then copies `/app` with its bundle onto `thecore`. Its two images are build args (`THECORE_BUILDER_IMAGE`, `THECORE_RUNTIME_IMAGE`, default the `:3` tags) only so the test suites can build on local images. **An app with its own `Dockerfile` must also build in two stages**, `bundle clean` included: a single-stage build that compiles native gems on `thecore` fails
- `thecore-runtime` carries the runtime libraries of the gems the apps load, `ping`, `poppler-utils`, `imagemagick`, `libvips42`, `smbclient`, `ca-certificates`, `curl` (the deploy compose's default backend healthcheck) and en_US.UTF-8 only. A library an app proves missing is added there (`test/images.sh` boots a fixture app with pg, nokogiri, ruby-vips and tiny_tds on it); its size has a budget in that suite, raised only deliberately
- The `scripts/` directory is copied into images at `/usr/bin/` (making scripts globally available)
- The `docker/` directory is copied into images at `/etc/thecore/docker/`
- Ruby and Rails never float to whatever is current at build time: the `FROM` of both bases names the full Ruby patch, equal to the host apps' `.ruby-version`, and `Dockerfile.dev` installs Rails with a minimum 8.1 patch (`~> 8.1.4, >= 8.1.4.1`: that release or a later 8.1.x, never 8.2). Bump both by hand together with the apps (`docs/adr/0003-ruby-and-rails-versions-pinned.md`, `test/version-pins.sh`).

### Image sizes

What the slim bases gained (spec #74, #78, #79), in MB as `docker image inspect` gives them. `test/images.sh` prints the four at every run and fails past the runtime budget (570 MB): add a row when a change moves them noticeably, so a regression is visible.

| Date | runtime | common | dev | deploy |
| --- | --- | --- | --- | --- |
| 2026-12-23, before (published `:3`) | none | 2164 | 2990 | 2169 |
| 2026-12-23, after #78 and #79 | 538 | 1894 | 1983 | 543 |
| 2026-12-24, with thecore_generators and rubocop (#92) | 538 | 1894 | 2034 | 543 |

## thecore_generators in the dev image

`thecore-workspace add-app --new` and `add-atom --new` generate with the thecore_generators the dev image holds, so the same image always generates the same repo (spec #76, #92). `Dockerfile.dev` pins it exactly, `ARG THECORE_GENERATORS_VERSION=X.Y.Z`, the only place the version is written: bump it there, with the image. rubocop and rubocop-rails, which autocorrect what it generates, are installed at the versions that gem itself names.

The gem comes from rubygems.org. A version that is not published yet comes from `build/thecore_generators-X.Y.Z.gem` (gitignored), which the Dockerfile prefers when it is there:

```bash
bin/thecore-generators-gem ../thecore_generators   # a checkout at the pinned version; needs docker, no Ruby
docker build -f Dockerfile.dev …                   # or any suite that builds the dev image
```

The script refuses a checkout of another version, and the pre-build hook of `bin/build-image` removes the file, so an image that gets pushed only ever holds the published gem: **publish thecore_generators X.Y.Z before the push to `release/3` that pins it**, else the build of the dev image fails on `gem install`.

## Submodules

The VS Code extension lives in `submodules/thecore_code_extension/` on branch `release/3`. No build reads it: the images don't know the extension's version (thecore_code_extension#55), and the extension has no devcontainer template.

When cloning this repository, use:
```bash
git clone --recurse-submodules <repo-url>
# or after cloning:
git submodule update --init --recursive
```

To update the submodule to the latest commit on its tracked branch:
```bash
git submodule update --remote submodules/thecore_code_extension
```
