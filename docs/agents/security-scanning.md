# Security scanning

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (CodeQL, secret scanning, Dependabot, Trivy). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

## Security scanning

Configured in the GitHub repository settings, plus one workflow:

- **CodeQL** default setup on the Actions workflows: on every push to `release/3`, on pull requests
  and weekly. Findings: Security → Code scanning.
- **Secret scanning with push protection**: a push containing a recognised secret is rejected. It
  is the only check that blocks anything. If it fires on a real secret, remove it from the commit and
  rotate the secret; never bypass it.
- **Dependabot alerts and security updates**, but no `dependabot.yml`: a version-update config would
  open pull requests raising `Dockerfile.common`'s `FROM ruby:…`, which must stay equal to the host
  apps' `.ruby-version` (ADR 0003).
- **Trivy** (`.github/workflows/trivy.yml`) scans the three published images, tag `:3`, for fixable
  HIGH/CRITICAL vulnerabilities after every successful "Build and Push Docker Images" run, and
  uploads the results to code scanning (one category per image). It has no cron of its own: the
  build runs every night at 02:00 UTC (`dist-upgrade` on a cache-less runner picks up the Debian
  security fixes published since the last build), and the scan that follows that **scheduled** build
  is the fail gate: it fails when something is found, so the owner gets GitHub's "workflow failed"
  mail. Scans after a push or a manual run only report. Before 2026-11-26 the scan ran on its own
  cron against the weekly image, so every Debian fix published mid-week left it red for days.
  Most findings are fixed by that rebuild or by raising the pinned Ruby patch. Its actions are
  pinned to commit SHAs, since the `aquasecurity` action tags were hijacked in March 2026: bump
  them by SHA. The Trivy release they install (`version:`) is the ATOM CI line's
  `ATOM_CI_TRIVY_VERSION` (`ci/versions.yml` on thecore `atom-ci/v3`, image by digest there):
  `bin/check-ci-versions` fails on any other, so bump Trivy on the line first, then here.
- **Image SBOM and scan of host images** (#26, thecore ADR 0016 and 0015): `scripts/docker-build.sh`,
  right after pushing a host (or frontend) image, runs `scripts/image-sbom.sh`. With the Trivy pinned
  on the ATOM CI line (`ATOM_CI_TRIVY_IMAGE` from the host's `ci/versions.yml` include; without it,
  read from `ATOM_CI_VERSIONS_FILE` or from `ATOM_CI_VERSIONS_URL`, default the line's `ci/versions.yml`
  on `atom-ci/v3`, the same two variables as `bin/check-ci-versions`; refused unless pinned by digest) it reads the pushed tag from the registry
  (`--image-src remote`, credentials as `TRIVY_USERNAME`/`TRIVY_PASSWORD` in the environment) and
  writes `sbom/image-<repo>-<version>.cdx.json` (CycloneDX 1.7, OS package licences thanks to #28)
  with its `.sha256`, then scans the digest that SBOM records into
  `security-reports/trivy-image-<repo>.json` (Trivy's own JSON). No SBOM fails the build job, so no
  release and no deploy follow; a failed scan only leaves a warning. The host's release step (the
  line's `ci/bin/gitlab-release store`) keeps the SBOM in the version's `sbom` package and the scan in
  `security-reports`, both linked from the GitLab Release. The vulnerability DB is cached in the
  docker volume `thecore-trivy-cache` of the runner's daemon.
- **Accepted findings** (`.trivyignore.yaml`): CVEs a rebuild cannot fix because upstream has not
  released the fix yet (e.g. Go modules, or the Go toolchain they are built with, inside Docker's
  `docker-buildx`/`docker-compose` plugins). Only the fail gate reads it; the Security tab keeps
  showing them. Each entry is scoped to the binaries that carry it by a non-empty `paths` list, has
  a `statement` and an `expired_at` at most a quarter ahead (`test/security-scan.sh`): when it
  expires the gate goes red again, so rebuild, and drop the entry if the finding is gone or extend
  it with the new evidence.
- Findings never block a release: GitHub notifies the owner. When one needs work, open a GitHub
  issue (see Agent skills in `CLAUDE.md`).
