# The layout

Every Workspace has the same folders, and `thecore-workspace` finds things by where they are, not by settings.

```
my-workspace/
  apps/<app>/          a host app: a product, or a customer's Rails app
  atoms/<gem>/         an ATOM: a reusable Thecore gem, one copy for all the apps
  companions/<name>/   a companion: a development tool, a frontend, an installer
  worktrees/           extra checkouts, one per ticket; never committed
  docs/guide/          this guide
  docs/adr/            the Workspace's own decisions
  .devcontainer/       the container
  CLAUDE.md            what AI agents read
  WORKSPACE.md         what is specific to this Workspace
  WORKSPACE.compose.yml, WORKSPACE.packages   what it adds to the container
  GLOSSARY.md          its terms
```

## Many repos, not one

Each folder in `apps/`, `atoms/` and `companions/` is a repo of its own, with its own branches, merge requests, pipeline and releases. The Workspace's folder is the **umbrella** repo: it records, as submodules, which repos there are and at which commit.

So look at where you are before you commit. Inside `apps/<app>` you commit to the app; at the Workspace's root, to the umbrella. When `git status` at the root says that `apps/<app>` is modified, that repo is at another commit than the recorded one, or has changes of its own: don't commit it by hand, [`thecore-workspace sync`](../maintaining/sync.md) does.

Host apps and ATOMs follow the branch `release/N` of the Workspace's major, companions their default branch.

## What you may edit

| Files | Written by | You |
| --- | --- | --- |
| `.devcontainer/`, `CLAUDE.md`, `docs/guide/`, `.thecore-workspace-stamp.json`, the marked block in `.gitignore` | `thecore-workspace`, at every update | never edit them, nor add files there: an [update](../maintaining/update.md) refuses to run over an edited file, and removes an added one |
| `WORKSPACE.md`, `WORKSPACE.compose.yml`, `WORKSPACE.packages`, `GLOSSARY.md`, `docs/adr/`, the rest of `.gitignore` | created once, then yours | edit and commit them in the umbrella; no command overwrites them |
| `.devcontainer/.env` | the container, at every opening | your machine's values, never committed; you may add lines |
| `apps/`, `atoms/`, `companions/` | the repos' own | as in any repo |

To change a generated file for good, change its source in [thecore_devcontainer](https://github.com/gabrieletassoni/thecore_devcontainer): every Workspace gets it with its next update.

## Worktrees

`worktrees/<app>-<ticket>/` is a second checkout of an app or ATOM, for working on two tickets at the same time, each with its own files and its own databases. How to make and remove one is in [From a ticket to release/N](../releasing/ticket-to-merge.md#2-create-the-branch).

Next: [Daily work](../daily-work/README.md). Back to [Start](README.md).
