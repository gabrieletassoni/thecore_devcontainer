# Conventional commits and semver

## Commits

Every commit message follows [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):

```
<type>(<scope>): <summary> (#<ticket>)

<body: what changed and why>
```

- **Types:** `feat` (new behaviour), `fix` (a bug fix), `docs`, `test`, `refactor`, `perf`, `build`, `ci`, `chore` (version bumps and the like).
- **Breaking changes** say so: `feat!:` or `fix!:` and a `BREAKING CHANGE:` footer explaining what to change.
- **The ticket** is referenced in the summary or the body, from the tracker the Workspace uses (`WORKSPACE.md`).
- One commit, one intent: a change and its tests go together; unrelated changes go in separate commits.

## Versions

Every gem, image and host app follows [Semantic Versioning](https://semver.org/):

- **MAJOR** is the Thecore major: it changes only with a new `release/N` line.
- **MINOR** grows with new behaviour (`feat`), **PATCH** with fixes (`fix`) only.
- Versions not yet stable use the forms of [Release channels](release-channels.md): `X.Y.Z-rc.N` for a host app's release candidates, `N.0.0.pre.N` for the first gems of a new major.
- A host app pins its ATOMs `~> MAJOR.MINOR`, so a minor or patch release of an ATOM reaches it only through a deliberate `bundle update`.
