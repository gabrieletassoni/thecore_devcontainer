# Commits and version bumps

How to write a commit message, and how to get the next version number from the commits since the last release. The format and the types are in [Conventional commits and semver](../rules/conventional-commits-and-semver.md).

## Writing the message

1. Look at what you staged (`git diff --staged`). If it does two unrelated things, make two commits.
2. Choose the type by asking what the change is for whoever uses the repo: something new they can do is `feat`; something that was wrong and is now right is `fix`; anything they cannot notice is one of the other types.
3. Choose the scope: the part of the repo it touches, one word (`orders`, `api`, `ci`).
4. Write the summary as an order, short, without a final full stop, and end it with the ticket.
5. In the body say why, and anything the next reader would not guess from the diff.

```
feat(orders): export the order list as CSV (#123)

Warehouse staff copied the list by hand into a spreadsheet. The export
has the columns of the screen, in the same order.
```

A breaking change also says what its users must do:

```
feat(api)!: return order dates in ISO 8601 (#124)

BREAKING CHANGE: clients that parse the old "dd/mm/yyyy" dates must read
ISO 8601 instead.
```

## From commits to the next version

List what is on `release/N` since the last stable version:

```bash
git fetch origin --tags
git tag --list --sort=-v:refname --merged origin/release/N | head     # the last versions
git log --oneline X.Y.Z..origin/release/N                              # everything since X.Y.Z
```

The strongest commit in the list decides:

| The list contains | Bump | From 3.4.2 to |
| --- | --- | --- |
| at least one `feat` | MINOR, PATCH back to 0 | 3.5.0 |
| no `feat`, at least one `fix` or `perf` | PATCH | 3.4.3 |
| only `docs`, `test`, `refactor`, `build`, `ci`, `chore` | none: usually nothing to release; PATCH if you need one, for example to ship updated dependencies | 3.4.3 |
| a breaking change (`!`, `BREAKING CHANGE:`) | never a new MAJOR on this line, see below | |

MAJOR is the Thecore major, so a breaking change cannot raise it on `release/N`. Avoid it: keep the old behaviour working next to the new one, and leave the removal to the next major's line. If it cannot be avoided, it is a MINOR bump, and the merge request and the release notes say what every host app must change.

One release has one bump, however many commits it holds. For a host app, count from the last stable `X.Y.Z`, not from the last release candidate.

## Where the version is written

- **An ATOM or another gem:** `VERSION` in `lib/<gem>/version.rb`.
- **A host app:** the `version` file at the repo's root, always the plain `X.Y.Z`, also while it is a release candidate.

If the repo keeps a `CHANGELOG.md`, add the new version's entry in the same commit. The commit is a `chore`:

```
chore(release): 3.5.0
```

How that commit reaches `release/N`, and what happens then, depends on the kind of repo: [Releasing a gem](gem-release.md) or [Releasing a host app](host-app-release.md).

Back to [Releasing](README.md).
