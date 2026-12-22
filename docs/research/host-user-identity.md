# Running the devcontainer as the host user (name, uid, gid, HOME) in every service

Research for issue #39 (map #37). Date: 2026-12-22. Options only: the decision is grilling ticket #44.

## Question

How can every service of a Thecore devcontainer run as the host user, so that:

- every file a service creates in a bind mount is owned by the host user,
- no recursive chown runs at startup or in the shell,
- `$HOME` has the same absolute path inside and outside (`/home/<host-user>` on Linux), so absolute paths baked by tools on the host (Claude Code's plugin registry, gh/glab logins, Copilot plugins) resolve without symlinks,
- Linux works first, and Docker Desktop on macOS and Windows does not break?

## Short answer

No single switch does all four. The pieces:

| Need | Mechanism that works | Caveat |
| --- | --- | --- |
| uid/gid of the app container | `updateRemoteUserUID` (default `true`) | Linux only; skipped if the host uid is taken by another user in the image; never renames the user or moves HOME |
| name + HOME path of the app container | Build-time rename in a derived layer: `usermod -l <host-user> -d <host-home> -m -u <uid>` + `groupmod`, fed by build args | Must not happen in the published `vscode-devcontainers-thecore` image (CI runs as its `vscode` user); everything that hardcodes `vscode` breaks (list below) |
| Host values reaching compose | `initializeCommand` writes `.devcontainer/.env` (pattern already used for `DOCKER_SOCKET_GID`, ADR 0006) | `$UID`/`$GID` are shell variables, not exported, so `${UID}` in compose is empty without it |
| Postgres, Redis as host uid | `user: "${HOST_UID}:${HOST_GID}"` + a bind-mount dir created by the host user beforehand | Fails on a named volume, on a dir Docker auto-creates (root), or on a dir owned by anyone else |
| Selenium, OpenLDAP | Leave them alone: they write nothing to bind mounts here | Selenium breaks with an arbitrary `--user` |

Measured on Linux with Docker Engine (host uid 1000) for this document; the macOS/Windows parts come from documentation and are not tested.

## 1. Mechanisms for the app container

### 1.1 `remoteUser`, `containerUser`, compose `user:`

- `containerUser`: "Overrides the user for all operations run as inside the container. Defaults to either `root` or the last `USER` instruction". `remoteUser`: the user the tools and lifecycle scripts run as; "Does not change the user the container as a whole runs as" ([devcontainerjson-reference.md](https://github.com/devcontainers/spec/blob/c95ffeed1d05/docs/specs/devcontainerjson-reference.md), lines 17-18).
- In compose scenarios the container user is the service's `user:` property ([devcontainer-reference.md](https://github.com/devcontainers/spec/blob/c95ffeed1d05/docs/specs/devcontainer-reference.md), line 170). Host apps generated today set `user: vscode` in compose and `"remoteUser": "vscode"`.
- Both accept variables: `${localEnv:VAR}` "Any" property, with an optional default `${localEnv:VAR:default}` (devcontainerjson-reference.md line 155). So `"remoteUser": "${localEnv:USER}"` is valid, but on Windows `USER` is not set (`USERNAME` is), and `HOME` may be missing there (the spec's own example is `${localEnv:HOME}${localEnv:USERPROFILE}`).
- The user must exist in the container's `/etc/passwd` when the CLI connects: it looks it up with `getent passwd` after the container is up and only warns if it is missing (devcontainers/cli `src/spec-common/injectHeadless.ts:239-249`, `src/spec-common/commonUtils.ts:597`).

### 1.2 `updateRemoteUserUID`

- Spec: "On Linux, if `containerUser` or `remoteUser` is specified, the user's UID/GID will be updated to match the local user's UID/GID to avoid permission problems with bind mounts. Defaults to `true`" (devcontainerjson-reference.md line 19; devcontainer-reference.md line 225: "optional task for Linux (only)").
- Implementation (devcontainers/cli at `2e62051d`, 2026-12-16): `getRemoteUserUIDUpdateDetails` returns early unless the host is Linux (macOS only behind an internal flag, `updateRemoteUserUIDOnMacOS: false` in `src/spec-node/devContainers.ts:253`), and skips `root` or a numeric user (`src/spec-node/containerFeatures.ts:436-444`). It builds a `<image>-uid` image with the host's `getuid()`/`getgid()` (`containerFeatures.ts:476-489`). For compose it applies to the devcontainer's `service` only (`src/spec-node/dockerCompose.ts:413`), never to sidecars.
- What the build does ([scripts/updateUID.Dockerfile](https://github.com/devcontainers/cli/blob/2e62051d/scripts/updateUID.Dockerfile)):
  - skips if the uid is already right, or if another user already owns the new uid (line 19-20: "User with UID exists");
  - keeps the old gid if another group owns the new gid (lines 22-24): on macOS-like gids (20 = `dialout` in Debian) the gid would not change;
  - rewrites `/etc/passwd`/`/etc/group` with `sed` and runs `chown -R` on the user's HOME once, at image build (line 31): a layer, not a runtime chown;
  - never changes the user's **name** or **HOME path**.
- Today the host uid (1000) equals `vscode`'s uid (1000, `useradd -ms /bin/bash vscode`, `Dockerfile.dev:55`), so it is a no-op for that developer; any developer with another uid on Linux already gets it.

### 1.3 The common-utils feature (`username`, `userUid`, `userGid`)

[devcontainers/features `src/common-utils`](https://github.com/devcontainers/features/tree/0eba3ba986df/src/common-utils), v2.7.2:

- Options `username` (default `automatic`), `userUid`, `userGid` (default `automatic`) (`devcontainer-feature.json`).
- `main.sh:456-470`: `automatic` picks `_REMOTE_USER`, else an existing uid-1000 user, else `vscode`.
- `main.sh:479-500`: if the user exists it only changes uid/gid (`groupmod --gid`, `usermod --uid`); otherwise it creates a new user with `useradd -m`. It never renames an existing user, so `username: <host-user>` on the Thecore image adds a **second** user next to `vscode`, with uid collisions if `userUid` is the host's 1000.
- `main.sh:534-541`: HOME is `/home/<username>` unless the user already has another one; it does not move HOME.
- Options can be `${localEnv:USER}`, but there is no host variable for the uid (see 1.5), so `userUid` cannot be derived without a wrapper.

Useful for an image built from scratch; on our image (which already has `vscode`) it would add a user rather than turn `vscode` into the host user.

### 1.4 Build-time rename in a derived image (build args)

Tried on `gabrieletassoni/vscode-devcontainers-thecore:3` with macOS-like values (uid 501, gid 20):

```dockerfile
FROM gabrieletassoni/vscode-devcontainers-thecore:3
USER root
ARG USERNAME USER_UID USER_GID
RUN groupmod -n "$USERNAME" vscode && groupmod -o -g "$USER_GID" "$USERNAME" \
 && usermod -l "$USERNAME" -d "/home/$USERNAME" -m -o -u "$USER_UID" -g "$USER_GID" vscode
USER $USERNAME
```

Result: `hostuser:x:501:20::/home/hostuser`, groups kept (`sudo`, `docker`), HOME moved with its files. Two side effects seen:

- `-o -g 20` duplicates gid 20 (`dialout`), so `id` prints `gid=20(dialout)`; harmless for file ownership, cosmetic in prompts.
- The image's `.bashrc` then fails on every shell: `chown: invalid user: 'vscode:vscode'` (from `Dockerfile.dev:74-75`).

Pros: name, uid, gid and HOME all match; done once per build (no runtime chown); works with any HOME path, including macOS `/Users/<host-user>` (`-d` takes any path). Cons: needs the host values as build args (1.5); every `vscode` reference must go; the image must be rebuilt per developer (it already is: every host app has its own `.devcontainer/Dockerfile`).

It must not go into the published image: the ATOM CI line runs jobs in `gabrieletassoni/vscode-devcontainers-thecore:3` (`test/ci-versions-drift.sh:22`), as its `USER vscode` (`Dockerfile.dev:60`).

### 1.5 Getting host values into compose: `.env` from `initializeCommand`

- `${localEnv:USER}`/`${localEnv:HOME}` work in devcontainer.json; compose sees the environment of the process running it (`${HOME}` is already used in compose here).
- `UID` and `GID` are bash shell variables, not exported: in a bash on the host `${UID}` is set but `env | grep ^UID=` finds nothing, so `${UID}` in compose interpolates to empty.
- The existing pattern solves exactly this: `initializeCommand` runs on the host and `.devcontainer/docker-socket-gid.sh` writes `.devcontainer/.env`, which compose reads (`docker-socket-gid.sh:11-26`, `docs/adr/0006-docker-socket-gid-from-the-host.md`). The same script, or a sibling, could write `HOST_USER`, `HOST_UID`, `HOST_GID`, `HOST_HOME`, consumed by compose `build.args`, `user:` and mount targets. Note that it currently overwrites `.env` with `>`: two writers must append or be merged.

### 1.6 Rename at container start (entrypoint)

An entrypoint running as root renames `vscode` from env vars, then drops to the user (`gosu`/`setpriv`) for `sleep infinity`. Pros: one image, no per-developer rebuild. Cons:

- the container must start as root (compose `user:` unset), the opposite of the current `user: vscode` that host apps added to stop root-owned files;
- race: the CLI reads `/etc/passwd` right after start (1.1), possibly before the rename;
- `usermod -m` moves HOME on every new container, and on a container with bind mounts under HOME (`~/.claude`, `~/.config/gh`, …) a move cannot cross mount points;
- features installed at build for `_REMOTE_USER` already baked paths under the old HOME.

Tools like `fixuid` follow this pattern; none of the official sources above recommend it for devcontainers.

### 1.7 Bind-mount targets

Today the mounts target `/home/vscode/...` (repo `.devcontainer/devcontainer.json:38-39`, `.devcontainer/docker-compose.yml:9`, and the extension's `templates/setupDevContainer/devcontainer.json:119-124`). With HOME equal on both sides they become `source=${localEnv:HOME}/.claude,target=${localEnv:HOME}/.claude`, and the symlink in `link-host-home.sh` is no longer needed. Docker creates a missing mount target as root, so each target's parent must already exist and belong to the user (true when HOME was created by `usermod -m`).

## 2. Sidecars

Run on Linux, Docker Engine, host uid/gid 1000:1000, fresh `mktemp -d` dirs, throwaway containers.

### 2.1 Postgres (`postgres:15-bookworm`, `postgres:18.7-trixie`)

| Case | Result |
| --- | --- |
| `--user 1000:1000`, bind dir owned by 1000 | initdb OK, server ready, `psql -U postgres` OK, restart OK; every file 1000:1000, PGDATA mode 700 (15 at `/var/lib/postgresql/data`, 18 at `/var/lib/postgresql` with PGDATA `/var/lib/postgresql/18/docker`) |
| `--user 1000:1000`, bind dir owned by 999 (left by a default run) | `initdb: error: could not access directory "/var/lib/postgresql/data": Permission denied` |
| `--user 1001:1001`, bind dir owned by 1000 | `initdb: error: could not change permissions of directory ...: Operation not permitted` |
| `--user 1000:1000`, bind source missing (Docker creates it as `root:root`) | same `Operation not permitted` |
| `--user 1000:1000`, new **named volume** | same `Operation not permitted`: the volume copies the image's dir, owned by `postgres` (999) |
| default (root entrypoint), bind dir | works, but the dir becomes `999:<gid>` mode 700: the host user can no longer read it |
| `pg_isready` without `-U` under `--user 1000` | `no attempt` (uid 1000 has no passwd entry for libpq); `pg_isready -U postgres`, as host apps' healthcheck has, works |

Why ([docker-library/docs postgres/content.md](https://github.com/docker-library/docs/blob/10036889f039/postgres/content.md), "Arbitrary `--user` Notes"; [docker-entrypoint.sh](https://github.com/docker-library/postgres/blob/5f4fd2610c1a/docker-entrypoint.sh)):

- "`postgres` doesn't care what UID it runs as (as long as the owner of `PGDATA` matches), but `initdb` does care (and needs the user to exist in `/etc/passwd`)". The Debian images now fake the passwd entry with `nss_wrapper` (entrypoint lines 68-95), which is why initdb succeeded as 1000 and printed `owned by user "postgres"`.
- As non-root the entrypoint only `chmod 00700 "$PGDATA" || :` (line 41); the `find ... -exec chown postgres` runs only as root (lines 51-59). So the dir must already be owned by the running uid.
- 18+: "The defined `VOLUME` was changed in 18 and above to `/var/lib/postgresql`" and PGDATA is `/var/lib/postgresql/18/docker` (content.md "PGDATA"; `18/trixie/Dockerfile:197-200`). A bind mount at 15's `/var/lib/postgresql/data` on 18 is not the data dir.
- Postgres refuses a PGDATA not owned by its uid or with group/other permissions; that is the reason a recursive `chown -R` by the devcontainer of a workspace that contains a Postgres data dir (owned by 999) breaks that database: after the chown its owner no longer matches the server's uid.

Options: (a) keep data in a **named volume** as today, running as the image's `postgres` user: not in a bind mount, so the "host-owned bind-mount files" rule does not apply, but data is not visible on the host; (b) bind mount + `user: "${HOST_UID}:${HOST_GID}"` + `initializeCommand` creating the dir on the host first (`mkdir -p`), so Docker never creates it as root.

### 2.2 Redis (`redis:7-bookworm`)

- `--user 1000:1000` with a bind-mounted `/data`: `dump.rdb` and `appendonlydir/` are created `1000:1000`. Works.
- Default (root): the entrypoint runs `find . \! -user redis -exec chown redis '{}' +` and drops to `redis` ([7.4/debian/docker-entrypoint.sh](https://github.com/docker-library/redis/blob/6a0352007d6a/7.4/debian/docker-entrypoint.sh), lines 10-13): a bind-mounted dir becomes `999:1000`, mode 700, unreadable by the host user.
- Host apps today run Redis with no volume at all, so nothing reaches the host.

### 2.3 Selenium (`selenium/standalone-chromium:4.54.0`)

- `--user 1000:1000` fails: `Home directory not accessible: Permission denied`, `/opt/bin/generate_config: ... /opt/selenium/config.toml: Permission denied`, grid never ready. In that image uid 1000 is `ubuntu`.
- The image is built for `seluser` 1200:1201 (`Base/Dockerfile:20-23,83-91,131-137` in [docker-selenium](https://github.com/SeleniumHQ/docker-selenium/blob/e1485ae52ac1/Base/Dockerfile)); the README's read-only-rootfs example keeps uid 1200 with tmpfs mounts, and for a bind-mounted downloads dir it says to `chown 1200:1201` the host dir first (README "Read-only root filesystem" and the downloads section).
- Host apps mount nothing into it: leave it as `seluser`. If downloads ever need a bind mount, that is the one place where host ownership needs a workaround (e.g. group-writable dir).

### 2.4 OpenLDAP (`osixia/openldap:1.5.0`)

- The container starts as root; at startup it sets the `openldap` user's uid/gid from `LDAP_OPENLDAP_UID`/`LDAP_OPENLDAP_GID` (default 911) with `usermod -o -u`/`groupmod -o -g`, then `chown -R openldap:openldap` `/var/run/slapd`, `/var/lib/ldap`, `/etc/ldap` unless `DISABLE_CHOWN=true` ([v1.5.0 startup.sh](https://github.com/osixia/docker-openldap/blob/v1.5.0/image/service/slapd/startup.sh), lines 46-79; README v1.5.0 lines 117-132, 409-411).
- Host apps mount only a read-only LDIF (with `--copy-service`), so nothing is written to the host. If its data dirs were ever bind-mounted, `LDAP_OPENLDAP_UID=${HOST_UID}`, `LDAP_OPENLDAP_GID=${HOST_GID}` is the image's own switch.

## 3. Docker Desktop

- **macOS.** Host users start at uid 501, primary gid 20 (`staff`). `updateRemoteUserUID` is skipped on macOS (1.2). Bind mounts go through VirtioFS, the default and only implementation with Docker VMM ([settings.md](https://github.com/docker/docs/blob/4649f6eccc5a/content/manuals/desktop/settings-and-maintenance/settings.md), line 50); since 4.80.0 osxfs is gone and "Calls to `chown` will succeed, but `stat` will not be affected" (release-notes.md lines 1213-1215); 4.96.0 fixed "transient `0:0` reporting" on VirtioFS bind mounts (line 453). Files written into a bind mount end up owned by the macOS user on the host whatever the container uid, so the ownership rule holds by construction; the HOME rule still needs the rename (HOME is `/Users/<host-user>`, so the target is that path, not `/home/<host-user>`). Gid 20 is `dialout` in Debian: see 1.4. Not verified on a Mac: what `stat` shows inside the container for bind-mounted files, and whether Postgres accepts a bind-mounted PGDATA there (chmod/chown are faked).
- **Windows / WSL2.** Docker recommends keeping bind-mounted sources in the WSL Linux filesystem, not the Windows one ([wsl/best-practices.md](https://github.com/docker/docs/blob/4649f6eccc5a/content/manuals/desktop/features/wsl/best-practices.md), line 26). There ownership is plain Linux (the WSL user, usually 1000), and with the folder opened from WSL the Dev Containers CLI runs as Linux, so `updateRemoteUserUID` applies (inference from 1.2, not tested). Opened from a Windows path, `${localEnv:USER}` and `${localEnv:HOME}` are empty: any `${localEnv:...}` used for the user name or HOME needs a default or the `.env` script must compute it.
- **Docker Desktop on Linux** also runs a VM with VirtioFS ([linuxfaqs.md](https://github.com/docker/docs/blob/4649f6eccc5a/content/manuals/desktop/troubleshoot-and-support/faqs/linuxfaqs.md), lines 37, 45-50): ownership behaves like macOS, not like Docker Engine. Not tested.

## 4. What breaks where `vscode` is hardcoded

In this repo (`release/3` at `e0c9ae9`):

| Where | What | Breaks if the user is renamed |
| --- | --- | --- |
| `Dockerfile.dev:55-60` | `useradd -ms /bin/bash vscode`, groups `sudo`, `docker`, `USER vscode` | the CI line runs as `vscode`: keep the published image's user, rename only in a derived layer |
| `Dockerfile.dev:65-77` | `.bashrc` written to `/home/vscode`; `bundle config set path` as vscode writes `/home/vscode/.bundle/config` | moves with `usermod -m`; shadowed anyway when `~/.bundle` is bind-mounted |
| `Dockerfile.dev:74-75` | `[ "$(stat -c %U ~)" = vscode ] \|\| sudo chown -R vscode:vscode ~` and the same for `$THECORE_APP_DIR` | `chown: invalid user: 'vscode:vscode'` on every shell (seen); and the "no recursive chown" rule says to remove it |
| `Dockerfile.dev:49-50` | `/usr/local/bundle` mode 1777 | not user-specific; root-owned binstubs from root feature installs are why host apps add `sudo chown -R vscode:vscode /usr/local/bundle` in `postCreateCommand` |
| `Dockerfile.dev:77-79` | `bundle config set path /workspaces/project/backend/vendor/bundle`, `WORKDIR /workspaces/project` | path layout, not user |
| `.devcontainer/devcontainer.json:8` | `postAttachCommand: sudo chown -R vscode:vscode ~` | recursive chown on every attach |
| `.devcontainer/devcontainer.json:34,38-42` | `link-host-home.sh '${localEnv:USER}'`, mounts to `/home/vscode/.claude*`, `remoteUser: vscode` | targets and user |
| `.devcontainer/docker-compose.yml:9` | `${HOME}/.docker/config.json:/home/vscode/.docker/config.json` | target |
| `.devcontainer/Dockerfile:12`, `library-scripts/*` | this repo's own devcontainer, `USERNAME=vscode` via the legacy script library | own image, separate from the published ones |
| `.devcontainer/docker-socket-gid.sh` | comments only | no |
| `scripts/` | no `vscode` | no |
| `Dockerfile.deploy`, `Dockerfile.common` | no `vscode` (deploy runs `USER root`) | no |
| `GLOSSARY.md:170-171`, `docs/agents/devcontainer.md:7,13`, `test/bashrc-chown.sh` | describe the `vscode` user and the guarded chown | docs and test to update |

In host apps' `.devcontainer/` (generated from the extension's `templates/setupDevContainer/`, public repo `thecore_code_extension` at `d96e650`):

- `docker-compose.yml`: `user: vscode` on the app service.
- `devcontainer.json`: `remoteUser: vscode`; mounts `~/.bundle`, `~/.gem`, `~/.claude`, `~/.claude.json` (and commented `~/.config/gh`, `~/.config/glab-cli`) to `/home/vscode/...`; `postCreateCommand` with `sudo chown -R vscode:vscode /usr/local/bundle` and `link-host-home.sh '${localEnv:USER}'`.
- `link-host-home.sh`: `sudo ln -s /home/vscode "/home/$HOST_USER"`, the workaround a host app ADR records for Claude Code's absolute plugin paths; it becomes unnecessary when HOME matches.
- `create-db-user.sql`: `CREATE USER vscode CREATEDB; CREATE DATABASE vscode WITH OWNER vscode;`. libpq defaults the role to the OS user name, so after a rename `psql` without `-U` looks for role `<host-user>`: the SQL would need the host user name (it runs inside Postgres' initdb hook, so it needs it as an env var).

Also: `git` refuses repos whose owner differs from the current uid ("dubious ownership"), which matters if any service runs git on bind-mounted repos with a different uid.

## 5. Options, side by side

| Option | Linux | macOS | WSL2 | Cost |
| --- | --- | --- | --- | --- |
| A. Status quo: `vscode` + `updateRemoteUserUID` + symlink | uid OK; name and HOME differ | uid not synced; ownership OK by VirtioFS; HOME differs | uid OK if opened from WSL | none; keeps the symlink and the chowns |
| B. Build-time rename in each host app's `.devcontainer/Dockerfile`, values from `initializeCommand` → `.env` → compose build args | all four criteria | name/HOME OK (`/Users/<host-user>`), uid 501 fine, gid 20 shared with `dialout` | OK in WSL fs; Windows paths need defaults | remove every `vscode` reference listed above; rebuild per developer (already the case) |
| C. B, but the rename layer lives in a script shipped in the published image (e.g. `/usr/bin/thecore-become-host-user`), called by a one-line `RUN` in each host Dockerfile | same as B | same as B | same as B | one place to maintain; published image keeps `vscode` for CI |
| D. Runtime rename in an entrypoint | works after start | same | same | root container, race with the CLI, HOME move vs bind mounts |
| E. common-utils with `username`/`userUid`/`userGid` | adds a second user, no rename | same | same | uid needs a wrapper anyway |

For the sidecars, independently of A-E:

| Service | Option 1 | Option 2 |
| --- | --- | --- |
| Postgres | named volume, image user (today) | bind mount + `user: ${HOST_UID}:${HOST_GID}` + host-side `mkdir -p` in `initializeCommand`; mount path per major version (15: `/var/lib/postgresql/data`, 18: `/var/lib/postgresql`) |
| Redis | no volume (today) | bind mount + `user:` |
| Selenium | `seluser`, no mounts (today) | not viable as arbitrary uid |
| OpenLDAP | root + `openldap`, no data mounts (today) | `LDAP_OPENLDAP_UID/GID` if data dirs get bind-mounted |

## Open points

- Not tested on macOS or Windows: in-container `stat` of VirtioFS bind mounts, Postgres on a bind-mounted PGDATA on macOS, `updateRemoteUserUID` under WSL2.
- `initializeCommand` writes `.env` with `>`; a second writer needs a merge.
- Which features install per-user state under `_REMOTE_USER_HOME` at build (claude-code, node, python): with option B they must run after the rename layer, which is the case for features (they build on top of the Dockerfile), but to be checked per feature.
- Whether the Workspace's single Postgres (map #37, spec 2) keeps its data in a named volume or in a bind mount under the Workspace folder.
