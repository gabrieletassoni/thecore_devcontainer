# Full CI

Every host app and ATOM, existing or new, runs every job of the ATOM CI line from day one, enabled and blocking:

- **tests**, with a measured coverage floor that is never lowered;
- **rubocop**;
- **secret detection**, together with the forge's secret scanning ([Secrets](secrets.md));
- **Brakeman**;
- **bundler-audit**;
- **SBOM**;
- **the licence gate**;
- **the ATOM pin check** (`~> MAJOR.MINOR` pins).

Rules:

- **Blocking means blocking.** A red job stops the merge. It is fixed, never disabled, skipped or made "allowed to fail".
- **One CI line.** Jobs, images and service versions come from the ATOM CI line of the major (in the `thecore` repo), included by reference. A repo never copies or edits them: a change goes to the line, and every repo gets it.
- **New repos start complete.** `thecore-workspace add-app --new` and `add-atom --new` generate the full CI for the target forge in the first commit, and every one of its checks passes in the first pipeline. A new ATOM's first pipeline also publishes its gem, so its last job, and only that one, stays red until the gem can be published: on GitHub to rubygems.org, through a pending trusted publisher you register (no API key); anywhere else, once the repo has the gem server's API key ([Create an ATOM](../creating/new-atom.md#3-first-steps-in-it)).
- **What passes locally passes in CI.** The Workspace's devcontainer and Postgres are on the versions the line pins.
