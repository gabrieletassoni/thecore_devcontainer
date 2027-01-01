# Branching and tags

Every repo of a Workspace (host apps, ATOMs, companions and the umbrella) follows one release-line model.

- **One line per major.** Each Thecore major `N` has a `release/N` branch: the integration line of that major. It is the default branch of host apps, ATOMs and the umbrella.
- **`release/N` is protected.** It changes only through merge requests (pull requests on GitHub) with a green pipeline. No approval is required, so nobody waits for a reviewer, and nobody can skip CI.
- **A branch and a merge request for every change.**
  - A single ticket gets a `feature/<ticket>` branch and one merge request into `release/N`.
  - A spec implemented as a whole gets one integration branch: its tickets merge into it locally, and one merge request takes it into `release/N`.
  - Parallel tickets each get their own worktree under the Workspace's `worktrees/` folder, so they progress side by side and land in the same release.
- **No direct pushes to `release/N`,** version bumps included: they go through a merge request like any other change. You may merge your own once its pipeline is green. The one exception is the umbrella, where `thecore-workspace sync` pushes the submodule pointers.
- **An ATOM is published when a new version reaches `release/N`.** When that pipeline is green, the ATOM CI line pushes the gem and creates the tag `X.Y.Z` itself. So merging a version bump into an ATOM's `release/N` **is** its release: do it only when you mean to release. Merging anything else runs tests and checks only.
- **A host app is published from a tag.** Merging into its `release/N` publishes nothing: its image and its deploys start only from a version tag (see [Release channels](release-channels.md)). An app that has not moved to release candidates yet still publishes at the merge: [how to recognise it](../releasing/host-app-release.md#before-you-start-does-this-app-release-this-way).
- **Who tags what.**
  - A gem's stable tag `X.Y.Z` is created by its own green pipeline, never by hand.
  - A host app's release candidate tag `X.Y.Z-rc.N` is created by a Maintainer on a commit of `release/N` whose pipeline is green, with no further approval.
  - A host app's stable tag `X.Y.Z` comes only from the promotion, the job `atom-ci-promote` that a Maintainer starts once the testers' OK is on the release's ticket. That run is the human approval. Nobody creates a stable tag by hand, even where the forge would let them.
- **The umbrella is not a release record.** It records submodule pointers, moved only by `thecore-workspace sync`. The release record is the tags and each host app's `Gemfile.lock`.
