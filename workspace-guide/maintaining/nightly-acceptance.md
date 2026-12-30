# The nightly acceptance

The commands that create repos can break without anybody changing them: a forge changes its API, a gem's new version fails in a new app. So every night thecore_devcontainer tries them for real. It creates a Workspace, a host app and an ATOM on GitHub with `new`, `add-app --new` and `add-atom --new`, waits for the first pipelines of the app and the ATOM, and deletes everything.

It runs [in thecore_devcontainer](https://github.com/gabrieletassoni/thecore_devcontainer/actions/workflows/forge-acceptance.yml), never in your Workspace, and never touches your repos.

The same check can also run on a GitLab, as a scheduled pipeline of a project there. If your forge has one, the Forge section of your [WORKSPACE.md](../../../WORKSPACE.md) is the place that says where; a red pipeline there means the same as below.

## Green

The latest version of the tool creates repos whose first pipeline is green. That is all it says: your own apps are checked by their own pipelines and by `thecore-workspace test --all`.

## Red

Something between the tool, the generators, the shared CI and the forge is broken, or the check itself could not run. The night opens an issue, "Nightly forge acceptance is red", [on thecore_devcontainer](https://github.com/gabrieletassoni/thecore_devcontainer/issues), with a link to the run, and adds a comment for each following red night.

**If you use a Workspace:**

- What you have keeps working. Only creating repos is in doubt.
- Read the issue before you run `add-app --new` or `add-atom --new`. If you already did and the first pipeline is red, compare the job with the one in the issue: it is probably the same cause, and nothing to fix in your repo.
- Put off `thecore-workspace update` until it is green, unless you need that version.

**If you maintain thecore_devcontainer:**

1. Open the run linked in the issue. Its log has the end of each red job's log, because the repos are already gone.
2. Find which part is to blame: the tool, `thecore_generators`, the ATOM CI line in `thecore`, a gem, the forge, or the check's own access (on GitHub a missing or refused credential of its App, on a GitLab an expired token: red too, since the night proved nothing).
3. Fix it in the repo it belongs to. thecore_devcontainer's images cannot go out meanwhile: each of its releases runs the same check on its own commit first and pushes nothing while it is red, so a fix there goes out as soon as it passes.
4. Start the workflow by hand, without waiting for the night, and close the issue when it is green.

Back to [Maintaining](README.md).
