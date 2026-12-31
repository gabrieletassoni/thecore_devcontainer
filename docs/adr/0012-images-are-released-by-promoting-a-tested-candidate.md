# The images are released by promoting a candidate that both forges tested

**Status**: accepted (2026-12-30, GitHub #118, #119, spec #101)

`release/3` used to push `:3`, `:latest` and the dated tag of the four images straight from the build. The forge acceptance ran at night, after the fact, and "no release while it is red" was a rule kept by hand, broken once already. The GitLab half of the acceptance could only run on the published `:3`, so it could only find a regression once every host app was pulling it.

**Decision**: no build gets a release tag. It becomes a candidate, both forges test it, and only a promotion moves the release tags to it, by digest.

- **Candidate**: `main.yml`, on `release/3` only, builds after the GitHub acceptance is green on the same commit, pushes `:3-candidate-<run id>-<attempt>` and leaves a record of the build (version, commit, the four digests) as an artifact of the run, for 14 days.
- **GitLab's acceptance**: that forge polls the public registry and tests a new candidate by digest. Nothing here calls it, so nothing here holds a credential for a private forge.
- **Promotion**: when it is green, that forge starts `promote.yml` with the digest. The same manifests get the release tags; nothing is rebuilt, so what is released is what was tested.
- **The starter checks the acceptance's result** (#131): a green acceptance leaves a record named after the digest in its own project, and the automation that starts the promotion refuses a digest without one. It reads it with its job's short-lived token, allowed there to read packages only: no credential to keep or renew.
- **A start by a person is refused** unless it says, with `without_gitlab`, that GitLab's result is skipped (#131).
- **What else may be promoted is decided in this repository**: a digest with a current record of `main.yml` on `release/3`, never an older build than the released one, neither by commit (an ancestor of the released commit) nor by build date.
- **An unknown released commit blocks nothing**: its record expires after 14 days, or its commit may be gone from the repository. Then only the dates decide.
- **Starting the promotion reuses one existing GitHub App** of the maintainer, that of another private automation, which already had `actions: write` on this repository. Its key stays where it was, and each promotion uses a one-hour token limited to this repository and to Actions. This is a deliberate exception to "any other automation gets its own App" (spec #101): a second App would have had the same permission on the same repository, and one more private key to keep. The acceptance App stays apart, because its key is in this public repository's secrets and may never reach a real repository.

## Considered options

- **Test after the release**: what was there. A regression reaches the host apps first.
- **A GitLab token in this repository's secrets**, to start the acceptance from here and read its result: a long-lived credential for a private forge in a public repository, which somebody has to renew.
- **GitLab moves the tags itself**: it would need the Docker Hub token, a second place able to release, with its own copy of the rules.
- **Rebuild after the green**: a rebuild picks up newer packages, so it is not the image that was tested.
- **A new App for the promotion**: see above.
- **Refuse a promotion when the released commit is unknown**: two weeks without a release would then block every later one.

## Consequences

- A release takes two acceptances, one after the other, and up to one polling interval.
- `promote.yml` itself cannot tell that GitLab's acceptance passed: it trusts a start by a GitHub App, and only the automation above has one with `actions: write` here.
- The maintainer can release while GitLab is down, by starting `promote.yml` by hand with `without_gitlab`: a deliberate recovery route (`docs/agents/build-and-release.md`, "Release path"). Such a build always passed the GitHub acceptance.
- Going back to an older build is not possible. Fix forward.
- Never re-run the run of an older commit to release something: its candidate is refused once a later commit is released.
- Covered by `test/image-release.sh`, `test/release-gate.sh` and `test/forge-acceptance.sh`.
