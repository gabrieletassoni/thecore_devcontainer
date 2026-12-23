# {{WORKSPACE_NAME}} glossary

The terms of this Workspace. Created once, never overwritten: add this Workspace's own terms below the seeded ones.

**Workspace**: the parent folder and its umbrella repo. Not a monorepo: the other repos stay separate, as submodules under `apps/`, `atoms/` and `companions/`.

**Host app**: a product or customer Rails app, under `apps/`.

**ATOM**: a reusable Thecore gem, under `atoms/`, checked out once and shared by every host app of the Workspace.

**Companion**: a Workspace repo that is neither a host app nor an ATOM, and is never a gem inside an app: the development tools (thecore_devcontainer, the VS Code extension thecore_code_extension, thecore_generators) and the base installer. Under `companions/`.

**Workspace guide**: the human entry point to working in a Workspace, complete without AI, in `docs/guide/`; the source of the rules the shared `CLAUDE.md` imports.
