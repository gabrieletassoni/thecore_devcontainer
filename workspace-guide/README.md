# The Workspace guide

This guide is the complete entry point for working in a Thecore Workspace, with or without an AI agent. It is generated from thecore_devcontainer and matches the version of `thecore-workspace` that rendered this Workspace: never edit it here, every update rewrites it. What is specific to this Workspace (its tracker, forge, gem servers, repos and customers) is in the Workspace's own `WORKSPACE.md`.

The guide is organised by task:

- [Start](start/README.md): from an empty machine to an open Workspace, and how it is laid out.
- [Daily work](daily-work/README.md): working on a host app, its databases, trying an ATOM change, tickets.
- [Creating](creating/README.md): adding a host app or an ATOM, existing or new.
- [Releasing](releasing/README.md): from a ticket's branch to a release, and the release channels.
- [Maintaining](maintaining/README.md): keeping a Workspace current and running Workspace-wide changes.
- [Rules](#rules): the working rules every repo of a Workspace follows.
- [By hand](by-hand/README.md): every skill flow, step by step, without AI.
- [Reference](reference/README.md): every `thecore-workspace` command.
- [Annexes](annexes/README.md): Docker in WSL, SSH keys, several GitHub accounts, the VS Code extension by hand.

## Rules

The working rules, one page each. Task pages link to them and never restate them; the Workspace's generated `CLAUDE.md` imports exactly these pages, so agents follow the same rules people read.

- [Branching and tags](rules/branching-and-tags.md)
- [Release channels](rules/release-channels.md)
- [Supported majors](rules/supported-majors.md)
- [CRA and security by design](rules/cra-and-security-by-design.md)
- [Secrets](rules/secrets.md)
- [Conventional commits and semver](rules/conventional-commits-and-semver.md)
- [Batched releases](rules/batched-releases.md)
- [Full CI](rules/full-ci.md)
- [Latest Rails](rules/latest-rails.md)
- [Agent-first, human-complete](rules/agent-first-human-complete.md)
- [A repo's own CLAUDE.md](rules/repo-claude-md.md)
