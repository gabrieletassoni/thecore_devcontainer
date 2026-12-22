# What the dev image contains and what can replace it

Research for issue #38 (map #37, "Thecore Workspace"). Measured on 2026-12-22 against
`origin/release/3` at `e0c9ae9` and the published `gabrieletassoni/vscode-devcontainers-thecore:3`
(built 2026-12-22T15:20Z, Ruby 3.3.14, Docker 29.10.2, Compose v5.8.1).

## The answer in short

- The image is three images in a chain: `thecore-common` (`Dockerfile.common`) is the base of both
  the dev image (`Dockerfile.dev`) and the deploy image `thecore` (`Dockerfile.deploy`). **Everything in
  `Dockerfile.common` ships in every production app image**, debugging tools and compilers included.
- **The dev image is also the CI job image.** The ATOM CI line sets
  `ATOM_CI_JOB_IMAGE: "gabrieletassoni/vscode-devcontainers-thecore:3"`
  (`thecore` repo, branch `atom-ci/v3`, `ci/versions.yml:10`), used by the ATOM jobs
  (`ci/gitlab/atom-ci.yml:50,213,271`, `gem-compile.sh` at `:256`) and by host apps' GitLab pipelines
  (tests, build with `sudo -E /usr/bin/app-compile.sh`, deploy with `/usr/bin/docker-deploy.sh`).
  Devcontainer features are applied only when a devcontainer is built, never in a CI job. So anything
  moved from the image into a feature disappears from CI unless CI gets its own image.
- The biggest weight is **not** the package list: it is the base `ruby:3.3.14-bookworm`
  (buildpack-deps, about 1.07 GB of layers), which already contains most of what `Dockerfile.common`
  lists again. `ruby:3.3.14-slim-bookworm` is 241 MB; on it the runtime libraries the apps need cost
  about 200 MB (`apt-get install --assume-no` on slim: libvips42, imagemagick, poppler-utils, smbclient,
  iputils-ping, libpq5, libyaml-0-2), and a build toolchain (build-essential, git, libpq-dev,
  libyaml-dev, pkg-config) about 383 MB more.
- Unused or redundant today, about **0.75 GB of the dev image** (about 0.4 GB of it also in every
  production image): `locales-all` (222 MB),
  docker **engine** (`docker-ce` + `containerd.io`, 199 MB; only the CLI is used, against the host
  socket), `libvips-dev`/`libvips-tools` (98 MB; only `libvips42` is needed), the 105 MB
  `chmod -R` layer, `software-properties-common` (56 MB), `libgirepository1.0-dev` (13 MB), `geoip-database` + `gridsite-clients` (12 MB), the
  .NET-runtime dependency set, `libcups2-dev`, `libcap-dev`, `freetds-dev`, the 19.9 MB of apt lists
  left in a `Dockerfile.dev` layer. `smbclient` (28 MB) is used by only two host apps.

## How it was measured

- Layer sizes: `docker history --no-trunc gabrieletassoni/vscode-devcontainers-thecore:3`.
- Marginal size of an item: in a throw-away container (`docker run --rm -u root`), `apt-mark auto
  <packages>`, then `apt-get -s autoremove`, summing `Installed-Size` of what would go. This is what
  dropping the item would save while every other listed package stays. 0 MB means the package is
  already pulled in by the base image or by another listed package.
- Users: every `Gemfile.lock`, `*.gemspec` and the Ruby/shell sources of the 13 release/3 host apps
  and the ATOMs checked out in the pilot Workspace, searched for the gem or the command.

## Image layers (dev image, uncompressed)

| Layer | Size | Source |
| --- | --- | --- |
| Debian bookworm rootfs | 133 MB | `ruby:3.3.14-bookworm` |
| curl, gnupg, wget, ca-certificates, … | 51.5 MB | buildpack-deps:bookworm-curl |
| git, mercurial, openssh-client, subversion, procps | 194 MB | buildpack-deps:bookworm-scm |
| gcc, g++, make, imagemagick, libmagickwand-dev, libpq-dev, libssl-dev, libyaml-dev, libxml2-dev, unzip, … | 619 MB | buildpack-deps:bookworm |
| Ruby 3.3.14 | 75 MB | ruby image |
| `apt-get dist-upgrade` | 22.3 MB | `Dockerfile.common:11-13` |
| the package list | 517 MB | `Dockerfile.common:15-65` |
| cleanup | 1.7 MB | `Dockerfile.common:68-72` |
| curl, gnupg, lsb-release, sudo, rsync again, apt lists not removed | 19.9 MB | `Dockerfile.dev:4-14` |
| Docker CE engine, CLI, containerd, buildx, compose | 359 MB | `Dockerfile.dev:21-25` |
| RubyGems 4.0.20, rake, rails, foreman, rufo, rubocop, ruby-lsp | 137 MB | `Dockerfile.dev:44-47` |
| `chmod -R 1777 /usr/local/bundle` (copies every installed gem into a new layer) | 105 MB | `Dockerfile.dev:49-50` |
| user, `.bashrc`, vsix | < 1 MB | `Dockerfile.dev:55-82` |

`docker images` reports 2.99 GB for the dev image; app images built `FROM gabrieletassoni/thecore:3`
are 2.58 GB locally.

## Item by item: `Dockerfile.common`

Marginal sizes are for the item alone (see "How it was measured").

| Item (line) | Used? By whom | Replacement | Marginal size |
| --- | --- | --- | --- |
| `ruby:3.3.14-bookworm` base (2) | yes, everything | `ruby:3.3.14-slim-bookworm` for runtime, plus an explicit build stage; or keep full for the dev/CI image only | ~1.07 GB vs 241 MB |
| `apt-get dist-upgrade` (11-13) | security fixes between ruby image releases | keep; Trivy (`.github/workflows/trivy.yml`) gates fixable HIGH/CRITICAL | 22 MB |
| `scripts/` → `/usr/bin/` (8) | `app-compile.sh`, `docker-build.sh`, `docker-deploy.sh`, `gem-compile.sh`, `image-sbom.sh`, `image-forbidden-paths.sh`, `labs-admin-credentials.sh`: CI only. `thecore-app-dir.sh`, `thecore-motd.sh`: dev shell only | CI scripts belong to the CI/dev image, not to production; the dev-shell ones to the dev image or to the Workspace | < 0.1 MB |
| `docker/` → `/etc/thecore/docker` (9) | `app-compile.sh` falls back to `/etc/thecore/docker/Dockerfile`; `docker-build.sh` uses `dockerignore.default`; `docker-deploy.sh` rsyncs it | same: CI image only | < 0.1 MB |
| `iputils-ping` (16) | yes, at runtime: `thecore_tcp_debug` runs the system `ping` (`lib/thecore_tcp_debug/probe.rb:30`); also used by a host pipeline's network check | keep in runtime | < 1 MB |
| `poppler-utils` (17) | yes, indirectly: Active Storage's PDF previewer runs `pdftoppm` for `blob.representable?`/`representation` (Action Text `_blob.html.erb` in host apps) | keep in runtime | < 1 MB |
| `libvips-tools` (18) | no: nothing calls the `vips` CLI | drop | 0 (shares deps) |
| `libvips-dev` (19) | the library yes: `ruby-vips` (in all 13 host locks via `image_processing`) loads `libvips.so.42` through FFI (`ruby-vips-2.3.0/lib/vips.rb:48`), no headers needed | replace both with `libvips42` | 98 MB saved |
| `imagemagick` (20) | yes: `mini_magick` in host apps (PDF report image handling in one host app) | already in the full base; keep in a slim runtime | 1 MB |
| `software-properties-common` (21) | no: no `add-apt-repository` anywhere; the Docker repo is added by hand (`Dockerfile.dev:14-17`) | drop | 56 MB |
| `build-essential` (22) | yes, at `bundle install`: bcrypt, bootsnap, msgpack, nio4r, puma, racc, prism, … compile from source | already in the full base; in a split build, build stage only | 0 |
| `freetds-dev` (23) | no longer: `tiny_tds` 3.4.1 is locked with platform gems (`x86_64-linux-gnu`, `aarch64-linux-gnu`) that bundle FreeTDS (`ports/x86_64-linux-gnu/lib/libsybdb.so.5`, `bin/tsql` inside the gem) | drop | 2 MB |
| `libcap-dev` (24) | no longer: added for `cap2` via `net-ping` (commit 9bb4af5); `thecore_tcp_debug` now runs the system ping and no host lock has `cap2` or `net-ping` | drop | 2 MB |
| `libcups2-dev` (25) | no: no `cups` gem in any lock; added 2021 (c1cfbff) | drop | 2 MB |
| `apt`, `ca-certificates`, `libc6`, `libstdc++6`, `zlib1g`, `libssl3` (26, 38, 48, 53-54, 61) | part of Debian or the base | drop from the list (no-op) | 0 |
| `git`, `openssh-client`, `gnupg`, `procps`, `wget`, `unzip`, `curl` (27-29, 31, 36, 39) | yes in dev and CI (`docker-deploy.sh` uses ssh, git everywhere) | already in the full base; in dev, also from `common-utils` | 0 |
| `rsync` (37) | yes: `docker-deploy.sh` (`remote_rsync`) in CI | CI image only | < 1 MB |
| `zip` (40) | not as a command (the `Zip::` hits are the rubyzip gem) | drop from runtime; dev convenience | < 1 MB |
| `jq` (44) | no script in this repo or the ATOM CI line uses it; handy in a dev shell | dev only (`common-utils` installs it) | 1 MB |
| `iproute2`, `lsof`, `htop`, `net-tools`, `psmisc`, `strace`, `ncdu`, `nano`, `vim-tiny`, `less`, `dialog`, `man-db` (30, 32-35, 41-43, 47, 58-60) | dev convenience; `ip route` in a host pipeline's network check | dev only: `common-utils` feature, or an `apt-packages` feature; not in production | 21 MB together |
| `lsb-release`, `apt-transport-https` (45-46) | `lsb_release -cs` in `Dockerfile.dev:15`; https transport is built into apt since 1.5 | `. /etc/os-release` instead; drop | < 1 MB |
| `libgcc1` (49) | does not exist in bookworm (`libgcc-s1`) | drop | not installed |
| `libgssapi-krb5-2`, `libicu-dev`, `liblttng-ust1` (50-52, with the libc6/libstdc++6/zlib1g/libssl3 above) | the old .NET Core runtime dependency list of the Microsoft devcontainer scripts; nothing here runs .NET (VS Code's own server does not need them) | drop | 1 MB (libicu-dev already in base) |
| `locales` + `locales-all` (55-56) | `LC_ALL/LANG/LANGUAGE=en_US.UTF-8` (79-81) needs one locale | generate only `en_US.UTF-8` with `locales` (`localedef`/`locale-gen`), or `C.UTF-8` which glibc ships built in | 222 MB saved (241 MB both) |
| `sudo` (57) | dev (`vscode` NOPASSWD) and CI (`sudo -E /usr/bin/app-compile.sh`); in production it is unused | dev: `common-utils` (creates the user and sudoers); CI image keeps it; drop from runtime | 5 MB |
| `gridsite-clients` (62) | no: only provides `urlencode`, never called; added 2021 | drop | 2 MB |
| `geoip-database` (63) | no: geocoder IP lookup is commented out and would use an online service | drop | 9 MB |
| `libgirepository1.0-dev` (64) | no: only the release/2 `poppler` (ruby-gnome) gem needed it; it appears in no release/3 host lock (only in a stale lock inside one ATOM checkout) | drop | 13 MB |
| `smbclient` (65) | yes, at runtime, in two host apps (SMB file share for an integration) | keep, or move to those host apps' own Dockerfile/devcontainer (`apt-packages` feature) | 28 MB |
| cleanup, `os/01_nodoc`, `os/02nocache` (4-5, 68-72) | yes; keeps `/usr/share/doc/*/copyright` for licence scanners (#28) | keep | — |
| `EXPOSE 3000` (83) | deploy image | keep in deploy only | — |

## Item by item: `Dockerfile.dev`

| Item (line) | Used? By whom | Replacement | Note |
| --- | --- | --- | --- |
| `ca-certificates curl gnupg lsb-release sudo rsync` (4-12) | all already installed by common/base | drop; this layer also leaves 19.9 MB of apt lists (no `rm -rf /var/lib/apt/lists/*` in the same RUN) | 19.9 MB |
| Docker repo + `docker-ce`, `containerd.io` (13-25) | **no**: the dev container and CI use the host socket (`/var/run/docker.sock` bind mount); the engine and containerd never run | devcontainer: `ghcr.io/devcontainers/features/docker-outside-of-docker` (CLI, buildx, compose; it also aligns the container's `docker` group GID with the host socket, which replaces `docker-socket-gid.sh` / ADR 0006). CI: `docker-ce-cli` + plugins only, or the line's `ATOM_CI_DOCKER_CLI_IMAGE` (`docker:29.10.2-cli`, `ci/versions.yml:33`) for build jobs | engine+containerd 199 MB, all Docker 339 MB |
| `docker-ce-cli`, `docker-buildx-plugin`, `docker-compose-plugin` | yes: `app-compile.sh`/`docker-build.sh` in CI, `docker compose` in dev | as above | 140 MB |
| `gem update --system 4.0.20`, `gem update rake` (44-45) | yes: the Bundler/RubyGems pin (comment at 30-43); host locks say `BUNDLED WITH 4.0.20` | keep in the image (a feature cannot pin RubyGems more simply) | part of 137 MB |
| `rails` (46) | `rails new` when generating apps (thecore_generators); apps use their own bundled Rails | keep, or `gem exec rails` on demand | part of 137 MB |
| `foreman`, `rufo`, `rubocop`, `ruby-lsp` (47) | rubocop and ruby-lsp: apps and ATOMs carry them in their Gemfile and the Ruby LSP extension uses the bundle; global copies serve only folders without a Gemfile. rufo: the `jnbt.vscode-rufo` extension in host devcontainers. foreman: `bin/dev` installs it when missing | keep rufo/foreman (small) or drop all four and rely on Gemfiles | small |
| `mkdir -p /usr/local/bundle && chmod -R 1777` (49-50) | the intent (world-writable gem dir) is real, but `-R` rewrites every gem file into a new 105 MB layer | do it in the same RUN as `gem install`, or `chmod 1777` only on the directories; with host-uid identity (#37 spec 1) it may go away | 105 MB |
| `useradd vscode`, sudo, docker group (55-58) | yes | `common-utils` (`username`, `userUid`, `userGid`, `sudoers`) plus `updateRemoteUserUID` (Linux only, default true: <https://containers.dev/implementors/json_reference/>); the host-user identity is #37's spec 1 | — |
| `.bashrc` lines (65-77) | yes: `THECORE_APP_DIR`, prompt, `BUNDLE_APP_CONFIG`, conditional chowns (`test/bashrc-chown.sh`), motd | belongs to the Workspace layout spec; the chowns go when identity matches the host user | — |
| `bundle config set path /workspaces/project/backend/vendor/bundle` (77) | written to `~/.bundle/config`, which host devcontainers bind-mount from the host, hiding it | drop or move to the app's `.bundle/config` | — |
| `COPY build/thecore.vsix` (81) | no: nothing installs it; host devcontainers get `gabrieletassoni.thecore` from the Marketplace | drop (keep `thecore-version.txt`, read by `thecore-motd.sh`) | 0.1 MB |
| `COPY build/thecore-version.txt` (82) | yes, `thecore-motd.sh` | keep | — |

## Duplicates between the image and host devcontainer features/services

Checked against a pilot host app's `.devcontainer/` (features: node, github-cli, gitlab-cli, git-lfs,
python, claude-code, pipx-package (an issue-tracker CLI), apt-packages graphviz; services: postgres, redis,
selenium, openldap).

- **python feature**: the image already has Debian's Python 3.11.2 (pulled by mercurial,
  software-properties-common and rsync in the base). The feature defaults to `version: os-provided`
  and `installTools: true`, which adds flake8, black, pylint, mypy, … (option list at
  <https://github.com/devcontainers/features/tree/main/src/python>). If it is there only for `pipx`,
  `installTools: false` or Debian's `pipx` package is lighter.
- **git** (base) and **git-lfs** (feature): no overlap.
- **node, gh, glab, claude-code, graphviz**: not in the image, no overlap.
- **Docker**: the image's engine overlaps with what `docker-outside-of-docker` would provide; today
  no host devcontainer uses that feature, they mount the socket by hand.
- **Services**: the image has client libraries only (`libpq-dev` from the base; `pg` 1.7.1 is even
  locked with platform gems carrying libpq). No PostgreSQL or Redis server in the image, so no
  overlap with the compose services.
- **User and sudo**: hand-made in `Dockerfile.dev:55-58`; `common-utils` would do the same
  (<https://github.com/devcontainers/features/tree/main/src/common-utils>, options `username`,
  `userUid`, `userGid`, `sudoers`; it warns about UID/GID 1000 already taken in the image).
- A host app's own `.devcontainer/Dockerfile` that purges `build-essential` after building something
  does not remove the compilers, because buildpack-deps marks gcc/make manual.

## Who depends on what

- **Production app images** (`docker/Dockerfile` → `gabrieletassoni/thecore:3` → `thecore-common`):
  run `bundle install` inside the final image (`docker/Dockerfile:8-13`), so they need the build
  toolchain at build time and keep it at runtime. A multi-stage `docker/Dockerfile` (build stage on the
  full image, runtime stage on slim + runtime libs) is what lets production drop compilers, debugging
  tools and the CI scripts.
- **CI jobs** (host apps on GitLab and ATOMs via the ATOM CI line): need Ruby, Bundler 4.0.20, the
  toolchain, git, ssh, rsync, sudo, docker CLI + buildx, `/usr/bin/*.sh`, `/etc/thecore/docker`.
- **Devcontainers**: everything CI needs, plus the dev shell (`.bashrc`, motd), the user, and the
  convenience tools.

## Options this points to (not decided here)

1. Split by role: `thecore-common` becomes a slim **runtime** base (slim Ruby + runtime libs, no CI
   scripts); a **build/CI** image (full Ruby + toolchain + docker CLI + CI scripts) is the
   `ATOM_CI_JOB_IMAGE` and the devcontainer base; dev-only conveniences move to features
   (`common-utils`, `docker-outside-of-docker`, `apt-packages`).
2. Keep one dev/CI image but slim it in place: drop the items marked "drop" above, replace
   `locales-all`, `libvips-dev`, the Docker engine, and fix the `chmod -R` and apt-lists layers.
   About 0.75 GB off the dev image and about 0.4 GB off every production image without changing
   any consumer.

## Not determined

- Whether any app outside the pilot Workspace (release/2 apps, other customers' private repos) still
  needs `libcups2-dev`, `libgirepository1.0-dev`, `geoip-database` or the .NET libraries.
- Compressed (pull) sizes; all figures above are uncompressed installed sizes.
- The exact package set of `common-utils` (its README does not list it; it is in the feature's
  `main.sh`).
