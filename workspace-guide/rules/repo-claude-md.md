# A repo's own CLAUDE.md

Every repo in a Workspace (host app, ATOM, companion) may have its own `CLAUDE.md`. It holds only what is specific to that repo:

- **What the repo is:** a few lines on its purpose and where things are in it.
- **Its commands:** how to run, test and lint it, where they differ from the Workspace's.
- **Its peculiarities:** the rules and traps that apply to this repo only, each with the reason or a pointer to the ADR.

It never restates the Workspace's rules (these pages) or the ATOM CI line's: it points to them. Anything that holds for every repo belongs in a rule page, and anything private to one Workspace (tracker, forge, gem servers, customers) belongs in that Workspace's `WORKSPACE.md`, never in a repo.

The Workspace's own `CLAUDE.md`, at the umbrella's root, is generated and never edited by hand.
