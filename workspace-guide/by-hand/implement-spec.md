# /implement-spec by hand

Build a whole spec: all its tickets on one **integration branch**, and one merge request into `release/N` at the end.

**You start from** a spec ([/to-spec by hand](to-spec.md)) split into tickets ([/to-tickets by hand](to-tickets.md)). **You end with** one merged merge request per repo that closes the spec and its tickets.

For a single ticket, use [/implement by hand](implement.md).

## 1. Read the graph

Read the spec and every ticket. The tickets are not a list to do from top to bottom: each says which others block it. Those whose blockers are all done are the **frontier**: they can be taken now, in any order, also by several people at the same time. Draw the graph if there are more than a few.

If several tickets need the same answer first (how an API works, where some code lives), find it once and write it down where everyone can read it, outside the repo or on the spec's ticket.

## 2. Create the integration branch

In each repo the spec changes:

```bash
git fetch origin
git switch --no-track -c feature/<spec> origin/release/N
git push -u origin feature/<spec>
```

After the first ticket is merged into it (step 4), open one **draft** merge request from `feature/<spec>` into `release/N`. A branch with no commits of its own can't open one. Its description names the spec and closes it and all its tickets:

```bash
gh pr create --draft --base release/N               # GitHub
glab mr create --draft --target-branch release/N    # GitLab
```

## 3. Take a ticket from the frontier

Assign it to yourself, and give it a worktree and a branch that start from the **integration branch**, not from `release/N`:

```bash
git -C apps/<app> fetch origin
git -C apps/<app> worktree add --no-track -b feature/<ticket> ../../worktrees/<app>-<ticket> origin/feature/<spec>
cd worktrees/<app>-<ticket>
bundle install
thecore-workspace db create
```

Build it with [/tdd by hand](tdd.md) and commit. Before you call it done, bring in what the others merged meanwhile, and run the suite again:

```bash
git fetch origin
git merge origin/feature/<spec>
bin/rails test
```

## 4. Merge it into the integration branch

There is no merge request for each ticket. From the repo's own checkout:

```bash
git switch feature/<spec>
git pull --ff-only
git merge --no-ff feature/<ticket>
bin/rails test
git push origin feature/<spec>
```

On a conflict, keep what both tickets meant, and read the other ticket if its intent isn't clear. The pipeline of the integration branch stays green: a red one is fixed before anything else is merged.

Remove the worktree, delete the ticket's branch, and run `thecore-workspace db prune`. Comment on the ticket that it is on the integration branch; it closes with the final merge.

## 5. Repeat

Each merge may unblock other tickets. Go back to step 3 until none is left. A ticket that needs something only someone else can give gets a comment saying exactly what, and you go on with the rest of the frontier.

If the spec changes an ATOM and the apps that use it, the ATOM's tickets come first. The apps try them with `thecore-workspace link <gem>`, and `thecore-workspace test <gem>` checks them all. An app's own merge request waits until the ATOM is published and in its `Gemfile.lock`.

## 6. Review the whole

When every ticket is merged, follow [/code-review by hand](code-review.md) on the integration branch, from `origin/release/N`, against the spec. Fix the findings in one go, on the integration branch.

## 7. Finish

1. Rewrite the merge request's description, so that it says what the whole does, and keep the lines that close the spec and its tickets. Add the review's two lists as a comment.
2. Mark it ready (`gh pr ready`, or `glab mr update --ready`), wait for the green pipeline, and merge.
3. Check that the spec and all its tickets are closed, and close by hand those that aren't.
4. Remove the last worktrees and run `thecore-workspace db prune`.

The skill this page follows: [implement-spec](https://github.com/mattpocock/skills/blob/main/skills/engineering/implement-spec/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
