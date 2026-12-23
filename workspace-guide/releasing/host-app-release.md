# Releasing a host app

A host app is released in two stages: a release candidate (rc) goes to the test server, and the rc the testers accept is promoted to stable, which customer installers can take. The rule is [Release channels](../rules/release-channels.md); who may create which tag is in [Branching and tags](../rules/branching-and-tags.md).

The image, deploy and promote jobs are part of each app's own CI file, set up together with its deployment. The CI of an app just created with `thecore-workspace add-app --new` runs the checks only: until those jobs are added, a tag on it deploys nothing. The app's `CLAUDE.md` says how it is deployed.

## 1. Prepare the version

1. Every ticket of this release is merged into `release/N`, and the ATOM versions it needs are published and in the app's `Gemfile.lock` ([Releasing a gem](gem-release.md)).
2. No ATOM is linked: `thecore-workspace status`.
3. Find the next version as in [Commits and version bumps](commits-and-versions.md) and write it in the `version` file, as plain `X.Y.Z`:

```bash
cd apps/<app>
git fetch origin
git switch --no-track -c feature/release-X.Y.Z origin/release/N
echo "X.Y.Z" > version
git commit -am "chore(release): X.Y.Z"
git push -u origin feature/release-X.Y.Z
```

4. Open a merge request into `release/N`, and merge it when it is green.

## 2. Tag the release candidate

When the pipeline of `release/N` is green on that commit:

```bash
git switch release/N && git pull --ff-only
git tag -a X.Y.Z-rc.1 -m "X.Y.Z release candidate 1"
git push origin refs/tags/X.Y.Z-rc.1
```

The tag's pipeline builds the image and deploys it to the test server. On GitLab, tags of this shape are created by Maintainers, so ask one if your push is refused.

Check that the pipeline ended green, open the app on the test server, and check that it shows version `X.Y.Z`. Then tell the testers what to try: the list of tickets since the last stable version (`git log --oneline <last stable>..X.Y.Z-rc.1`), on the ticket that will hold their answer.

## 3. If the testers find a problem

Open a ticket, fix it and merge it into `release/N` like any other ([From a ticket to release/N](ticket-to-merge.md)). The version file does not change: the version is still `X.Y.Z`, not yet released. When `release/N` is green, tag the next candidate, `X.Y.Z-rc.2`, and the testers start again from it. A candidate's tag is never moved.

The one reason to change the version is that a `feat` came in after a version that only had fixes: then bump it to the MINOR it needs and start again from its `rc.1`.

## 4. Promote it to stable

1. The testers write their OK, naming the exact candidate (`X.Y.Z-rc.N`), on the ticket.
2. A Maintainer opens the pipeline of that candidate's tag on the forge and starts its manual **promote** job, giving the ticket with the testers' OK. If you are not a Maintainer, ask one: any of them can do it.
3. The job checks that the pipeline is green, publishes the tested image as `X.Y.Z` without rebuilding it, and creates the stable tag `X.Y.Z`.

Never create the stable tag yourself, even when the forge would let you: a tag pushed by hand skips the testers' OK. If the job is red, read its log, fix the cause and start it again.

Check the result: `git ls-remote --tags origin X.Y.Z` shows the tag, and the registry shows the image `X.Y.Z` with the same digest as the candidate's.

## 5. Customer installers

An installer takes stable versions only. To give a customer the new version, change its installer's repo, on a branch and with a merge request like any other change:

1. Set the app's image to the new version, pinned by tag and digest: `<image>:X.Y.Z@sha256:<digest>`. Read the digest from the registry's page, or with `docker buildx imagetools inspect <image>:X.Y.Z`.
2. Merge it when green, and release the installer the way its own `CLAUDE.md` or README says.
3. On the customer's side, the installer's update script applies it. It refuses a release candidate; if it refuses your version, the image was not promoted.

Which customers run which app is in the Customers section of your [WORKSPACE.md](../../../WORKSPACE.md), and where the installers are is in its Repos section.

## 6. Close the release

Close the release's tickets with the version that ships them, and run `thecore-workspace sync` from the Workspace's root.

Back to [Releasing](README.md).
