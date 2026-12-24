# From a ticket to release/N

One ticket, one branch, one merge request (a pull request on GitHub). This is the git and forge side of a ticket; how to build the change itself is in [/implement by hand](../by-hand/implement.md). For a spec with several tickets, use [/implement-spec by hand](../by-hand/implement-spec.md) instead. The rule behind these steps is [Branching and tags](../rules/branching-and-tags.md).

## 1. Take the ticket

Open the ticket in your tracker (the Tracker section of your [WORKSPACE.md](../../../WORKSPACE.md)), check that nothing it depends on is still open, and assign it to yourself.

## 2. Create the branch

Go into the repo to change, `apps/<app>` or `atoms/<gem>`, and start from the tip of `release/N`:

```bash
cd apps/<app>
git status                # must be clean
git fetch origin
git switch --no-track -c feature/<ticket> origin/release/N
```

To work on several tickets at the same time, give each one its own worktree instead, and its own databases:

```bash
git -C apps/<app> fetch origin
git -C apps/<app> worktree add --no-track -b feature/<ticket> ../../worktrees/<app>-<ticket> origin/release/N
cd worktrees/<app>-<ticket>
bundle install
thecore-workspace db create
```

An ATOM change you want to try inside your apps is easier in `atoms/<gem>` itself, because `thecore-workspace link` points the apps at that folder.

## 3. Commit

Commit each finished step with its tests, with a message as described in [Commits and version bumps](commits-and-versions.md). Leave the version alone: the bump belongs to the release, not to the ticket.

```bash
git add -p
git commit
```

## 4. Check locally, then push

Run what the pipeline runs, so that it does not come back red:

```bash
bin/rails test            # in a host app
bundle exec rake test     # in an ATOM
rubocop                   # in both
```

An ATOM linked into your apps is also tested in them: `thecore-workspace test <gem>`. Then push:

```bash
git push -u origin feature/<ticket>
```

## 5. Open the merge request

```bash
gh pr create --base release/N                 # GitHub
glab mr create --target-branch release/N      # GitLab
```

The target is always `release/N`. In the description write what changed and why, how you tested it, and the reference that closes the ticket (`Closes #<ticket>` when the tracker is the forge's own, otherwise the ticket's link).

## 6. Review it

Review your own merge request with [/code-review by hand](../by-hand/code-review.md). Nobody has to approve it, but every important finding is fixed on the branch before the merge.

## 7. Wait for a green pipeline

```bash
gh pr checks --watch      # GitHub
glab ci status --live     # GitLab
```

If a job is red, open its log, reproduce it locally, fix it, commit and push again: the pipeline restarts by itself. What each job checks, and why none of them is ever switched off, is in [Full CI](../rules/full-ci.md). If `release/N` moved and conflicts with your branch, merge it in and push:

```bash
git fetch origin
git merge origin/release/N
```

## 8. Merge

```bash
gh pr merge --merge --delete-branch           # GitHub
glab mr merge --remove-source-branch          # GitLab
```

Merging a ticket releases nothing: the change waits on `release/N` for the next release.

## 9. Clean up

Close the ticket if the merge did not close it, with a comment linking the merge request. Then put the checkout back on the release line, so that `thecore-workspace sync` can move it again:

```bash
git switch release/N
git pull --ff-only
git branch -d feature/<ticket>     # unless the merge command already deleted it
```

If you used a worktree, remove it and its databases, from the Workspace's root:

```bash
git -C apps/<app> worktree remove ../../worktrees/<app>-<ticket>
git -C apps/<app> branch -d feature/<ticket>
thecore-workspace db prune
```

Next: [Commits and version bumps](commits-and-versions.md). Back to [Releasing](README.md).
