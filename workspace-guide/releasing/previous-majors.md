# Previous majors

When a newer `release/N` exists, the older ones still in use receive some fixes and not others: [Supported majors](../rules/supported-majors.md) says which. This page is how to take one there.

Below, `release/N` is the current line and `release/M` an older one that is still supported.

## 1. Decide where the fix goes

1. Is it a security fix? If not, it goes to `release/N` only: say so on the ticket, and stop here.
2. List the older lines still supported: the Customers section of your [WORKSPACE.md](../../../WORKSPACE.md) says which major each customer uses.
3. For each one, check that the problem is there too. A vulnerable dependency shows up in that line's bundler-audit job; for a bug in our own code, run the test that reproduces it on that line.
4. Open one ticket per line and link them to the first one.

## 2. Fix the current line first

Take the fix into `release/N` as in [From a ticket to release/N](ticket-to-merge.md), keep it as small as you can, and release it.

## 3. Take it to the older line

Work in a worktree, so that your checkout stays on the current line. The older line may need another version of Ruby or Rails: if its `bundle install` refuses to run in your Workspace, use the Workspace of that major.

```bash
git -C apps/<app> fetch origin
git -C apps/<app> worktree add --no-track -b feature/<ticket> ../../worktrees/<app>-<ticket> origin/release/M
cd worktrees/<app>-<ticket>
git cherry-pick -x <commit>        # -x records the original commit
bundle install
thecore-workspace db create
```

If it does not apply cleanly, resolve the conflict in favour of the older line's code and bring over only the fix, never the new behaviour around it. For a vulnerable gem there is usually nothing to cherry-pick: run `bundle update <gem> --conservative` on that line.

Bring the regression test too, run the whole suite, push, and open the merge request **into `release/M`**. The forge proposes the default branch, so check the target.

## 4. Release it

Bump the PATCH of that line's own last version and release from `release/M`, exactly as for the current line: [Releasing a gem](gem-release.md) or [Releasing a host app](host-app-release.md), reading `release/M` for `release/N`. A security fix is not held back for a batch ([CRA and security by design](../rules/cra-and-security-by-design.md)).

If the fix is in an ATOM, each host app on that major takes it with `bundle update <gem> --conservative` and makes its own release; the ticket is done when the app's customers can install it.

## 5. Record it

On each line's ticket, write the version that contains the fix, then close it. When no customer uses an older major any more, a Maintainer records that its line is no longer supported in your [WORKSPACE.md](../../../WORKSPACE.md).

Back to [Releasing](README.md).
