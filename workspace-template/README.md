# Workspace template

The single source of every Thecore Workspace's generated files (spec #75). The dev image ships it at
`/usr/share/thecore/workspace-template/` and `thecore-workspace-render.sh <target> <name> <major>`
writes it into a Workspace. Never edit a rendered copy: change it here.

- `generated/` is **always rewritten**. Its files overwrite the Workspace's at every render; the
  folders listed in the renderer's `MANAGED_DIRS` (`.devcontainer/`, `docs/guide/`) are replaced whole, so a file
  dropped here disappears from Workspaces too, except `.devcontainer/.env` (per host, gitignored).
- The **Workspace guide** comes from `workspace-guide/` next to this folder (dev image:
  `/usr/share/thecore/workspace-guide/`) and is rendered into `docs/guide/`, replaced whole. The
  generated `CLAUDE.md` imports `WORKSPACE.md` and every page of `docs/guide/rules/`, nothing else;
  its command section (between the `thecore-workspace commands` markers) is filled by the renderer
  with `thecore-workspace help --markdown`, the tool's command source, and the guide's
  `reference/README.md` (between the `thecore-workspace reference` markers) with
  `thecore-workspace help --reference`. `bin/check-workspace-guide` keeps the guide, `help` and
  this `CLAUDE.md` consistent (blocking in CI).
- `owned/` is **created once**: a file is written only when the Workspace has none, and never
  overwritten. These are the Workspace's own files (`WORKSPACE.md`, `WORKSPACE.compose.yml`,
  `WORKSPACE.packages`, `GLOSSARY.md`, `docs/adr/`) and the layout folders' `.gitkeep`.
- `gitignore.block` is the managed block of the Workspace's `.gitignore`, between the
  `# BEGIN thecore-workspace` and `# END thecore-workspace` lines; the rest of the file is the
  Workspace's.
- `rails/database.yml` is not rendered: it is the standard `database.yml` of host apps and ATOM dummy
  apps (database names from the folder), which thecore_generators emits; `thecore-workspace-db.sh`
  follows the same naming rule.
- `generated/.devcontainer/devcontainer-lock.json` locks the devcontainer features: regenerate it
  after changing them with `npx -y @devcontainers/cli@0 upgrade --workspace-folder
  workspace-template/generated` (`test/workspace.sh` brings the Workspace up with `--frozen-lockfile`).
- In every file, `{{WORKSPACE_NAME}}` and `{{THECORE_MAJOR}}` are replaced with the render's
  arguments.
- `.devcontainer/host-identity.sh` and `.devcontainer/heal-stale-containers.sh` are not copied here:
  `Dockerfile.dev` adds the canonical copies from this repo's `.devcontainer/` to `generated/.devcontainer/`.

Tested end to end by `test/workspace.sh`.
