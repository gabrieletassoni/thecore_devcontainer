# Dev container

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (vscode-devcontainers-thecore shell setup, motd, healing containers left on a deleted network). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

### Dev Container (vscode-devcontainers-thecore)

The dev image runs as user `vscode` with passwordless sudo (the group-based `%sudo` rule) and Docker group membership; CI jobs use it as it is. A Workspace devcontainer builds a derived image that renames `vscode` to the host user (see "Host identity" below). The `.bashrc`, which works for whatever name the user ends up with, configuration sets `THECORE_APP_DIR` to the mounted app's folder, printed by `thecore-app-dir.sh`: the first folder with a `Gemfile` under `/workspaces/*/`, then `/workspaces/*/*/` (the same order `thecore-motd.sh` uses), so `/workspaces/app` for apps created from the thecore samples and `/workspaces/project/backend` for the extension's scaffold, falling back to the latter when none is mounted. Then:
- `APPBIN=$THECORE_APP_DIR/bin`
- `COMPOSE_PROJECT_NAME=thecore_test`
- `BUNDLE_APP_CONFIG=$THECORE_APP_DIR/.bundle`
- the prompt's version read from `$THECORE_APP_DIR/version`
- Gems installed into `vendor/bundle` inside the workspace
- `$THECORE_APP_DIR/.bundle/config` created only when the app folder exists (with no app mounted the fallback path is not created)

`.bashrc` runs no `chown` and names no `vscode`: it runs on every interactive shell, including the one VS Code's environment probe (`userEnvProbe: loginInteractiveShell`) gives up on after about 10 s, and the former ownership self-heal (a conditional recursive `sudo chown -R vscode:vscode` of `~` and of the app folder) once made the devcontainer fail to open with "Unable to resolve your shell environment". Ownership now comes from the identity itself: the container user is the host user, so every file is already theirs (#74). `test/host-identity.sh` checks that `bash -i` prints no error and calls no `chown`.

The working directory inside the container is `/workspaces/project`.

`.bashrc` also runs `thecore-motd.sh` on every new shell. It compares `/etc/thecore/thecore-version.txt` (the Thecore extension version baked into this image at build time, written alongside `build/thecore.vsix` by `bin/hooks/package-vscode-extension.sh`) against the `.devcontainer/.thecore-template-version` of the app mounted under `/workspaces/*/` or `/workspaces/*/*/` (so both `/workspaces/app`, the thecore samples' layout, and `/workspaces/project/backend`, the extension's, are found whatever the shell's cwd; stamped with the extension version by the "Thecore 3: Setup Devcontainer" command when it scaffolds `.devcontainer/`). If the scaffold predates the image, it prints a warning suggesting the user regenerate `.devcontainer/`. Silent no-op if either file is missing (legacy scaffolds, non-dev images, or projects not using this generator). Tested by `test/thecore-motd.sh`.

### Heal containers left on a deleted network

VS Code starts a compose devcontainer with `docker compose up --no-recreate`, so containers stopped while their network was deleted (a `docker network prune`, a Docker upgrade) failed every start with `network <id> not found`, reboots included. `.devcontainer/heal-stale-containers.sh`, run by `initializeCommand` on the host, removes that project's containers so compose recreates them; volumes are kept, and healthy, running or other folders' projects are left alone (`docs/adr/0005-heal-containers-left-on-a-deleted-network.md`). This is the canonical copy: every Thecore app carries the same file, as do `thecore_code_extension`'s `templates/setupDevContainer/` and `thecore`'s `samples/devcontainer/` (fetched by `thecore_generators`'s App template). Change it here, run `test/heal-stale-containers.sh`, then copy it to all of them.

### Docker socket group from the host

The app container bind-mounts the host's `/var/run/docker.sock`, which keeps the host's group id; the image's `docker` group has its own (996), so on most hosts `vscode` got `permission denied` and Docker worked only through `sudo`. `.devcontainer/docker-socket-gid.sh`, run by `initializeCommand` on the host after the heal script, writes the socket's gid to `.devcontainer/.env` (gitignored), and `docker-compose.yml` adds it to the app container with `group_add: ["${DOCKER_SOCKET_GID:-996}"]` (`docs/adr/0006-docker-socket-gid-from-the-host.md`). It takes effect when the container is created: rebuild it after the host's gid changes. Canonical copy, like the heal script: change it here, run `test/docker-socket-gid.sh`, then copy it to every app and scaffolding source.

### Host identity

Inside a Workspace devcontainer the developer is themselves: same user name, uid, gid and HOME path as on the host, so files created in bind mounts are theirs on both sides and absolute paths stored by host tools (Claude Code plugins, gh and glab logins, git worktrees) work unchanged (spec #74). Three pieces, tested together by `test/host-identity.sh`:

- **Host-side capture**, `.devcontainer/host-identity.sh`, run by the Workspace devcontainer's `initializeCommand` on the host. It writes `HOST_USER`, `HOST_UID`, `HOST_GID` and `HOST_HOME` to `.devcontainer/.env` (gitignored), rewriting only those four keys and keeping every other line. Where the host gives no identity (a Windows path, `id` unavailable) it writes them empty and warns that the container stays `vscode`. It always exits 0, so it never stops the folder from opening. Canonical copy, like the heal script: change it here, run the suite, then copy it to the Workspace template.
- **Rename script**, `/usr/bin/thecore-host-user.sh <user> <uid> <gid> <home>`, in the dev image (copied by `Dockerfile.dev`), run as root at build time:
  - renames `vscode` and its primary group to `<user>`, sets `<uid>` and `<gid>`, moves HOME to `<home>` (creating its parent, e.g. `/Users` on macOS) and chowns only the moved home;
  - keeps `sudo` and `docker` (creating a missing group, and the `%sudo ALL=(ALL) NOPASSWD:ALL` rule if absent);
  - `<gid>` already taken by another group (gid 20 on macOS is Debian's `dialout`): that group becomes the user's primary group, no group is renamed;
  - `<uid>` already taken by another user: fails naming both (`uid 33 is taken by user www-data in the image; cannot give it to <user>`), so a build never yields a half-renamed user;
  - any value empty: a no-op with a warning, the user stays `vscode`;
  - already renamed: a no-op.
- **Derived image**: the published dev image plus one `RUN` of the rename with the `.env` values as build args, then `USER` the host user (`vscode` when empty). `test/fixtures/host-identity/Dockerfile` is the recipe; the Workspace devcontainer template (spec #75) uses the same form, with `remoteUser`/`containerUser` set to `${localEnv:USER}`, `updateRemoteUserUID: false`, and the Workspace mounted at `${localWorkspaceFolder}`.

The published dev image itself is not renamed: it still runs as `vscode`, as CI jobs expect.

Platforms: Linux is the target. On macOS (Docker Desktop) HOME is `/Users/<user>` and uid/gid are what the rename sets, best effort; from a Windows path the user stays `vscode`.

### Workspace template

Every Workspace's devcontainer, `CLAUDE.md` and layout come from one template, `workspace-template/`, which the dev image ships at `/usr/share/thecore/workspace-template/` together with its renderer `/usr/bin/thecore-workspace-render.sh <target folder> <workspace name> <thecore major>` (spec #75; the extension's `templates/setupDevContainer/` and thecore's `samples/devcontainer/` are no longer the source and are removed in later tickets). The renderer takes only those three arguments and asks nothing; the name must be a compose project name (lowercase, digits, `-`, `_`), the major a number. Spec 3's `thecore-workspace new`/`update` call it.

- **Generated, always rewritten:** the files of `generated/` (`.devcontainer/`, `CLAUDE.md`) and the Workspace guide (`docs/guide/`, from this repo's `workspace-guide/`, shipped at `/usr/share/thecore/workspace-guide/`; `THECORE_WORKSPACE_GUIDE` overrides it). The folders in the renderer's `MANAGED_DIRS` (`.devcontainer/`, `docs/guide/`) are replaced whole, so a hand edit or a stray file disappears; `.devcontainer/.env` (per host, gitignored) is kept. The `.gitignore` block between `# BEGIN thecore-workspace` and `# END thecore-workspace` (`worktrees/`, `.devcontainer/.env`, `Gemfile.workspace` and its lock) is replaced in place; every other line is the Workspace's.
- **Workspace-owned, created once:** the files of `owned/` (`WORKSPACE.md`, `WORKSPACE.compose.yml`, `WORKSPACE.packages`, `GLOSSARY.md`, `docs/adr/`, and the `.gitkeep` of `apps/`, `atoms/`, `companions/`, `worktrees/`), written only when missing.
- **Placeholders:** `{{WORKSPACE_NAME}}` and `{{THECORE_MAJOR}}` in any template file.
- **Adding a file:** put it under `generated/` or `owned/` at its path in the Workspace; a new folder replaced whole goes in `MANAGED_DIRS`. The canonical `.devcontainer/host-identity.sh` and `heal-stale-containers.sh` are not duplicated in the template: `Dockerfile.dev` copies them into `generated/.devcontainer/` in the image.

The shared `CLAUDE.md` and the rules (#85):
- **Rule pages** are written once, for humans, in `workspace-guide/rules/` (branching and tags, release channels, supported majors, CRA and security by design, secrets, conventional commits and semver, batched releases, full CI, latest Rails, agent-first human-complete, a repo's own `CLAUDE.md`). They never address agents and never contain an import (`@path`) of their own. Spec #77 builds the rest of the guide around them.
- **The generated `CLAUDE.md`** says it is generated, imports `WORKSPACE.md` and every rule page by its `docs/guide/rules/` path, and nothing else, and adds only the agent section (`/ask-matt` first; the agent authorisation: own MR merged on a green pipeline and a clean `/code-review`, gem and host-app pre-release tags on green, never a stable host-app tag), the layout and a pointer to the guide. A new rule page must be added to its imports too.
- **Command section:** between `<!-- BEGIN thecore-workspace commands ... -->` and `<!-- END thecore-workspace commands -->` the template holds a placeholder that `thecore-workspace` (#87) replaces with the commands by intent, from the same source as `help`.
- **Seeds:** `WORKSPACE.md` with the sections Tracker, Forge, Gem servers, Repos, Customers; `GLOSSARY.md` with the map's terms (Workspace, host app, ATOM, companion, Workspace guide). Both are Workspace-owned.

The rendered devcontainer:
- `devcontainer.json`: compose files `docker-compose.yml` and `../WORKSPACE.compose.yml`; `initializeCommand` runs, on the host, the identity capture, the heal script and `host-logins.sh` (creates any missing `~/.claude`, `~/.claude.json`, `~/.config/gh`, `~/.config/glab-cli`, `~/.ssh`, `~/.docker/config.json`, so a mount never fails); the Workspace is mounted at `${localWorkspaceFolder}`, which is the `workspaceFolder`; `remoteUser`/`containerUser` are `${localEnv:USER}`, `updateRemoteUserUID` is false.
- `Dockerfile`: the derived image, `FROM` the major's published dev image (`THECORE_DEV_IMAGE` in the environment overrides it, e.g. with a locally built one), the rename with the `.env` identity as build args, then `~/.config` and `~/.docker` created as the user (the mounts below them would otherwise make them root's). Its build context is the Workspace, cut to `WORKSPACE.packages` by `Dockerfile.dockerignore`.
- `docker-compose.yml`: the compose project is named after the Workspace (`name:`); service `app` built from the Dockerfile, `sleep infinity`, with those host logins bind-mounted at the same paths (`${HOME}`: compose runs on the host), `~/.ssh` read-only. They are here and not in devcontainer.json's `mounts` because the devcontainer CLI turns those into compose short syntax and drops `readonly`. `app` has `PGHOST=db`, `PGUSER=postgres` and no `DATABASE_URL`, and starts once `db` is healthy.
- `db`: the Workspace's one Postgres, on the ATOM CI line's image (`ATOM_CI_POSTGRES_IMAGE`; `bin/check-ci-versions` fails when the template's `db` is missing, comes from a `${VARIABLE}` or drifts), data on the named volume `db-data`, `POSTGRES_HOST_AUTH_METHOD=trust` with the default `postgres` superuser, **no published port** (only the compose network reaches it, which is what makes trust safe and keeps throwaway passwords out of git), `max_locks_per_transaction=1024` (parallel suites), `max_connections=300`, healthcheck `pg_isready -U postgres`.

### Workspace databases

Every host app, ATOM dummy app and worktree has its own databases on the Workspace's Postgres (spec #75). The base name is the folder directly under the Workspace's `apps/`, `atoms/` or `worktrees/` (a Workspace is the folder with `WORKSPACE.md`) holding the app, with `-` turned into `_`; outside a Workspace (CI, a lone clone) it is the git work tree's root folder. Development is `<base>_dev`, test `<base>_test`, and Rails appends its own `_N` for parallel tests (`shop_app_test_0`). So `apps/shop-app` → `shop_app_dev`/`shop_app_test`, `atoms/my_atom/test/dummy` → `my_atom_test`, `worktrees/shop-app-42` → `shop_app_42_*`: tests never touch a development database, and a ticket's worktree never shares data with the app it came from.

- **Standard `database.yml`:** `workspace-template/rails/database.yml` (dev image: `/usr/share/thecore/workspace-template/rails/database.yml`), self-contained ERB, for host apps and ATOM dummy apps; spec 3's generators emit it, existing repos adopt it in their migration sweep. Production takes only `DATABASE_URL`, and `DATABASE_URL`, when set, still wins in every environment (Rails' own merge), so the ATOM CI line's jobs and production are unchanged. Host and role come from libpq's `PGHOST`/`PGUSER`.
- **DB script:** `/usr/bin/thecore-workspace-db.sh create|drop|reset|prune [folder]` (default the current folder, any folder inside an app, ATOM or worktree), with `psql` (`postgresql-client` in the dev image). `create` creates the missing `_dev`/`_test` (empty: Rails' `maintain_test_schema` loads the schema), `drop` drops them and their `_N` copies `WITH (FORCE)`, `reset` is both; `prune` drops every `*_dev`/`*_test` (and `_N`) database of the folder's Workspace whose folder no longer exists under `apps/`, `atoms/` or `worktrees/`. It refuses a folder that is in a Workspace but in none of those (the umbrella root). Same naming rule as the `database.yml`: change both together. Spec 3's `thecore-workspace db` wraps it.

`test/workspace.sh` renders a Workspace with the dev image, adds fixture submodules (two minimal Rails apps and an ATOM with a dummy app, all on the standard `database.yml`) and brings it up with the devcontainer CLI, with a throwaway host HOME.
