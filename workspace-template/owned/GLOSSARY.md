# {{WORKSPACE_NAME}} glossary

The terms of this Workspace. Created once, never overwritten: add this Workspace's own terms below the seeded ones.

**Workspace**: the parent folder and its umbrella repo. Not a monorepo: the other repos stay separate, as submodules under `apps/`, `atoms/` and `companions/`.

**Host app**: a product or customer Rails app, under `apps/`.

**ATOM**: a reusable Thecore gem, under `atoms/`, checked out once and shared by every host app of the Workspace.

**Companion**: a Workspace repo that is neither a host app nor an ATOM, and is never a gem inside an app: the development tools (thecore_devcontainer, the VS Code extension thecore_code_extension, thecore_generators) and the base installer. Under `companions/`.

**Workspace guide**: the human entry point to working in a Workspace, complete without AI, in `docs/guide/`; the source of the rules the shared `CLAUDE.md` imports.

**Release candidate (rc)**: a version of a host app offered to the testers, named by its tag `X.Y.Z-rc.N`. It reaches the test server only, never a customer.

**Stable release**: the version `X.Y.Z` of a host app that customers may receive. It is always a release candidate that the testers accepted.

**Promotion**: the act of a Maintainer that turns an accepted release candidate into the stable release, with the very image the testers tried.

**Testers' OK**: the testers' written acceptance, on the release's ticket, of one exact release candidate. An OK for `rc.1` says nothing about `rc.2`.

**Release evidence**: the test, security and SBOM reports produced with a release candidate and kept forever with the stable release it becomes.
