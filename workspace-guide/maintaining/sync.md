# Keep the repos in step

The umbrella records one commit for each app, ATOM and companion. When something is merged in those repos, your checkouts and the recorded commits are behind. `thecore-workspace sync` moves both.

## 1. Look

```bash
thecore-workspace status
```

One line for each repo, with the branch it follows and its state:

| State | Meaning | What to do |
| --- | --- | --- |
| `up to date` | at the tip of its branch | nothing |
| `behind 3` | the forge has 3 commits more | `sync` |
| `not recorded` | at another commit than the umbrella records | `sync` |
| `dirty` | files changed or added, not committed | commit them, or throw them away |
| `unpushed 2` | 2 commits only on your machine | push them |
| `off-branch (on feature/42)` | on a ticket's branch | finish the ticket, or leave it |
| `detached` | on no branch, as after a first checkout | `sync` |
| `not initialised` | you did not check it out | nothing, or [check it out](../start/clone-a-workspace.md#3-check-out-the-repos-you-need) |
| `linked: order_notes` | it runs on a local ATOM | [unlink](../daily-work/try-an-atom.md#4-unlink) when you are done |

## 2. Sync

```bash
thecore-workspace sync
```

It brings each clean repo to the tip of its branch, records the new commits in the umbrella with one commit, and pushes it. It never touches work in progress: a repo with local changes, unpushed commits or another branch is skipped, and named with the reason at the end. Fix the reason and run it again when you like; nothing is lost by waiting.

`sync` pushes only when it moved something. After an `add-app` or another commit of yours in the umbrella, use `git push`.

After it, in the apps that moved: `bundle install` and `bin/rails db:prepare`.

If you took changes from others with `git pull` in the umbrella, run `sync` too: `git pull` alone does not move the repos inside.

## If the push is refused

- **Someone else pushed first:** `git pull --rebase`, then `git push`, both in the umbrella. If git answers that everything is up to date, the other sync had already recorded the same commits.
- **You may not push:** only a Maintainer can push to the umbrella's `release/N`. Ask one to run `sync`; your checkouts are already up to date.

If the umbrella has no repo on the forge, `sync` commits and says that it was not pushed.

The umbrella is no record of what was released: that is in the tags and in each app's `Gemfile.lock` ([Branching and tags](../rules/branching-and-tags.md)).

Back to [Maintaining](README.md).
