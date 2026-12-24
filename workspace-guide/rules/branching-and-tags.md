# Branching and tags

Every repo of a Workspace (host apps, ATOMs, companions and the umbrella) follows one release-line model.

- **One line per major.** Each Thecore major `N` has a `release/N` branch: the integration line of that major. It is the default branch of host apps, ATOMs and the umbrella.
- **`release/N` is protected.** It changes only through merge requests (pull requests on GitHub) with a green pipeline. No approval is required, so nobody waits for a reviewer, and nobody can skip CI.
- **A branch and a merge request for every change.**
  - A single ticket gets a `feature/<ticket>` branch and one merge request into `release/N`.
  - A spec implemented as a whole gets one integration branch: its tickets merge into it locally, and one merge request takes it into `release/N`.
  - Parallel tickets each get their own worktree under the Workspace's `worktrees/` folder, so they progress side by side and land in the same release.
- **Direct pushes** to `release/N` are only for version bumps and tags.
- **Merging publishes nothing.** A push to `release/N` runs tests and checks only. Publishing a gem, an image or a deploy starts only from a version tag (see [Release channels](release-channels.md)).
- **ATOMs publish earlier than that today.** The ATOM CI line publishes a gem as soon as a new version reaches `release/N`: when that pipeline is green it pushes the gem and creates the tag `X.Y.Z` itself. So merging, or pushing, a version bump into an ATOM's `release/N` **is** its release: do it only when you mean to release.
- **Who tags what.**
  - A gem's stable tag `X.Y.Z` is pushed on a green pipeline, with no further approval.
  - A host app's pre-release tag `X.Y.Z-rc.N` is pushed on a green pipeline, with no further approval.
  - A host app's stable tag `X.Y.Z` comes only from the promote job, started by a Maintainer of the forge group. That run is the human approval. Stable tags are protected.
- **The umbrella is not a release record.** It records submodule pointers, moved only by `thecore-workspace sync`. The release record is the tags and each host app's `Gemfile.lock`.
