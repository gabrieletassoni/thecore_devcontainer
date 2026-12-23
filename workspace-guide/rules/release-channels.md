# Release channels

Releases start only from tags. What a tag publishes depends on the kind of repo.

## Host apps

- **`X.Y.Z-rc.N` is a test release.** Its image is deployed only to the test server.
- **`X.Y.Z` is a stable release.** It is also offered to customer installers.
- **Promotion by digest.** The image tested as an rc is published as stable by its digest, without a rebuild. The rc image therefore already carries version `X.Y.Z`; the rc number is a separate field.
- **The promote job.** Any Maintainer of the forge group can start it. It checks that the pipeline is green, asks for the ticket holding the testers' OK, and creates the stable tag with a group token, never a personal one. No step depends on one named person.
- **Installers take stable versions only,** pinned by tag and digest. Their update script refuses an rc.

## Gems (ATOMs)

- **No rc channel.** A tag `X.Y.Z` publishes a stable gem.
- A gem reaches a customer only through a host app's `Gemfile.lock`, so the host app's rc is the gate.
- While a new major is being built, its gems are pre-releases `N.0.0.pre.N`.

## Everything

- **Publishing happens only from tags,** never from a push to a branch ([Branching and tags](branching-and-tags.md)).
- Versions follow semver ([Conventional commits and semver](conventional-commits-and-semver.md)).
