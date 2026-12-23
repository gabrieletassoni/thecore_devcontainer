# Releasing a gem

How an ATOM (or any other gem of the Workspace) becomes a published version and reaches the host apps. When to release is in [Batched releases](../rules/batched-releases.md); what a gem's tag means is in [Release channels](../rules/release-channels.md).

## 1. Check that the line is ready

1. Every ticket of this release is merged into `release/N`, and the last pipeline of `release/N` is green (`gh run list --branch release/N`, or `glab ci status --branch release/N`).
2. The merged code works in your host apps. From the Workspace's root:

```bash
git -C atoms/<gem> switch release/N && git -C atoms/<gem> pull --ff-only
thecore-workspace link <gem>       # every app that uses it; --app <app> for one
thecore-workspace test <gem>       # the ATOM's suite and the linked apps' suites
thecore-workspace unlink <gem>
thecore-workspace status           # nothing is left linked
```

If the release includes several ATOMs that need each other, link them together (`thecore-workspace link <gem> <other-gem>`), and release first the one the others depend on.

## 2. Bump the version

Find the next version as in [Commits and version bumps](commits-and-versions.md), then:

```bash
cd atoms/<gem>
git switch --no-track -c feature/release-X.Y.Z origin/release/N
# edit VERSION in lib/<gem>/version.rb, and CHANGELOG.md if there is one
bundle install                     # refreshes Gemfile.lock, if the repo commits one
git commit -am "chore(release): X.Y.Z"
git push -u origin feature/release-X.Y.Z
```

Open a merge request into `release/N` and merge it when it is green. The rules also allow pushing this commit directly to `release/N`, but the repos `thecore-workspace` creates accept merge requests only, so the merge request always works.

Merge it only when you mean to release. In a repo whose pipeline publishes on a new version (next step), this merge **is** the release.

## 3. Tag it

Wait for the pipeline of `release/N` to be green, then see whether it already created the tag:

```bash
git fetch origin --tags
git ls-remote --tags origin X.Y.Z
```

- **The tag is there.** The repo's pipeline publishes a new version by itself when all its jobs are green, and creates the tag right after. This is what the ATOM CI line does today; the comment at the top of the repo's CI file says so. Don't tag by hand.
- **The tag is not there and the CI file says that a tag publishes.** Create it on the commit that is now the tip of `release/N`:

```bash
git switch release/N && git pull --ff-only
git log -1                         # the merged version bump
git tag -a X.Y.Z -m "Version X.Y.Z"
git push origin refs/tags/X.Y.Z
```

- **The tag is not there and the CI file says that a new version publishes.** The publish job failed or did not run: read its log and run it again. Don't tag by hand, because the pipeline would take the version as already published.

The tag is the bare version, without a `v`. A published tag is never moved or deleted: if the version is wrong, release the next one. Creating a stable tag needs the Maintainer role on the forge.

## 4. Check that it is published

A public ATOM is on rubygems.org:

```bash
gem list <gem> --remote --exact --all
```

A private one is on the gem server named in the Gem servers section of your [WORKSPACE.md](../../../WORKSPACE.md); add `--source <its address>`. The forge's release page for the tag also holds the release's SBOM and reports.

## 5. Take it into the host apps

A published gem changes no app until the app updates it. In each app that needs it, on a `feature/<ticket>` branch as in [From a ticket to release/N](ticket-to-merge.md):

```bash
cd apps/<app>
bundle update <gem> --conservative
bin/rails test
git commit -am "build(deps): <gem> X.Y.Z (#<ticket>)"
```

If the app's code needs the new minor version, raise its pin in the `Gemfile` too, for example from `"~> 3.4"` to `"~> 3.5"`. If the new version has migrations, run `bin/rails db:migrate` and commit the changed `db/schema.rb`.

The app's users get it with the app's own release: [Releasing a host app](host-app-release.md).

Finally, from the Workspace's root, `thecore-workspace sync` moves the umbrella's submodule pointers to the new tips.

Back to [Releasing](README.md).
