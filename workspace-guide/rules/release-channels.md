# Release channels

A gem is released by its version reaching `release/N`, a host app by a tag.

## Host apps

- **`X.Y.Z-rc.N` is a test release.** Its image is deployed only to the test server.
- **`X.Y.Z` is a stable release.** It is also offered to customer installers.
- **Promotion by digest.** The image tested as an rc is published as stable by its digest, without a rebuild. The rc image therefore already carries version `X.Y.Z`; the rc number is a separate field.
- **The promote job.** Any Maintainer of the forge group can start it. It checks that the pipeline is green, asks for the ticket holding the testers' OK, and creates the stable tag with a group token, never a personal one. No step depends on one named person.
- **Installers take stable versions only,** pinned by tag and digest. Their update script refuses an rc.

## Gems (ATOMs)

- **Published when a new version reaches `release/N`.** The green pipeline of the merged version bump pushes the gem and then creates the tag `X.Y.Z`, which nobody pushes by hand ([Releasing a gem](../releasing/gem-release.md)).
- **No rc channel.** Every version published this way is a stable gem.
- A gem reaches a customer only through a host app's `Gemfile.lock`, so the host app's rc is the gate.
- While a new major is being built, its gems are pre-releases `N.0.0.pre.N`.

## Everything

- **Only a green pipeline publishes,** never a person from their machine ([Branching and tags](branching-and-tags.md)).
- Versions follow semver ([Conventional commits and semver](conventional-commits-and-semver.md)).
