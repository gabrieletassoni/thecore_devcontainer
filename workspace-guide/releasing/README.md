# Releasing

From a ticket to a release, by hand. Read the pages in this order the first time:

1. [From a ticket to release/N](ticket-to-merge.md): the branch, the commits, the merge request, the green pipeline, the merge.
2. [Commits and version bumps](commits-and-versions.md): writing the commit message and finding the next version from the commits.
3. [Releasing a gem](gem-release.md): an ATOM's version bump, tag and publication, and taking it into the host apps.
4. [Releasing a host app](host-app-release.md): the one page for a whole release: the version, the release candidate on the test server, the testers' OK, the promotion to stable, the customers, and what to do when a job is red.
5. [Previous majors](previous-majors.md): taking a security fix to an older `release/N`.

What these pages follow, and never repeat, are the rules: [Branching and tags](../rules/branching-and-tags.md), [Release channels](../rules/release-channels.md), [Batched releases](../rules/batched-releases.md), [Conventional commits and semver](../rules/conventional-commits-and-semver.md), [Supported majors](../rules/supported-majors.md).

In every command, `release/N` stands for your Workspace's release line (`release/3` for Thecore 3), `<ticket>` for the ticket's id in your tracker, and `X.Y.Z` for a version. The forge commands are given for GitHub (`gh`) and GitLab (`glab`); the forge's web pages do the same. Which forge, tracker and gem servers your Workspace uses is in the Forge, Tracker and Gem servers sections of your [WORKSPACE.md](../../../WORKSPACE.md).

Back to [the guide's index](../README.md).
