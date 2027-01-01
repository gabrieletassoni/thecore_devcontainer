# Release channels

A gem is released by its version reaching `release/N`, a host app by a tag.

## Host apps

- **`X.Y.Z-rc.N` is a release candidate (rc).** It is offered to the testers: its image is deployed only to the test server, never to a customer.
- **`X.Y.Z` is a stable release.** It is always a release candidate that the testers accepted, and the only kind of version customers may receive.
- **The testers' OK** is written on the release's ticket and names one exact release candidate. It says nothing about the next one.
- **Promotion** turns the accepted release candidate into the stable release: the same image, by its digest, without a rebuild. The app in a release candidate therefore already says `X.Y.Z`; the rc number is a separate field. Only the newest release candidate of a version can be promoted.
- **Any Maintainer can promote,** with the manual job `atom-ci-promote`. It checks that the pipeline is green, asks for the ticket with the testers' OK, and creates the stable tag with a group token, never a personal one. No step depends on one named person.
- **Release evidence** (the test, security and SBOM reports) is stored with the release candidate and kept forever with the stable release it becomes.
- **Installers take stable releases only,** pinned by tag and digest.
- **On GitLab only, for now.** Releases of host apps on GitHub are not available yet.

The steps, and how to recognise an app that has not moved to this mechanism yet, are in [Releasing a host app](../releasing/host-app-release.md).

## Gems (ATOMs)

- **Published when a new version reaches `release/N`.** The green pipeline of the merged version bump pushes the gem and then creates the tag `X.Y.Z`, which nobody pushes by hand ([Releasing a gem](../releasing/gem-release.md)).
- **No release candidates.** Every version published this way is a stable gem.
- A gem reaches a customer only through a host app's `Gemfile.lock`, so the host app's release candidate is the gate.
- While a new major is being built, its gems are pre-releases `N.0.0.pre.N`.

## Everything

- **Only a green pipeline publishes,** never a person from their machine ([Branching and tags](branching-and-tags.md)).
- Versions follow semver ([Conventional commits and semver](conventional-commits-and-semver.md)).
