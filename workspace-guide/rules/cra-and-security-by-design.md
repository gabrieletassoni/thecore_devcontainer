# CRA and security by design

Every Workspace builds software that falls under the EU Cyber Resilience Act (CRA). Security is designed in, never added at the end.

- **Secure by default.** A new app, ATOM, service or setting starts in its safest configuration: no default passwords, nothing exposed that is not needed, least privilege for every account and token.
- **Known vulnerabilities block.** Dependency audits (bundler-audit) and static analysis (Brakeman) run in every pipeline and block it ([Full CI](full-ci.md)). A finding is fixed, usually by a conservative update of the affected gem, never silenced without a recorded reason.
- **Every release is described.** Every gem and image release ships its SBOM, and the licence gate blocks dependencies whose licence is not allowed.
- **Vulnerabilities are handled.** A reported or found vulnerability becomes a ticket, is fixed on the current major and on every supported previous major ([Supported majors](supported-majors.md)), and is released as soon as it is fixed, without waiting for the next batch.
- **Secrets never live in git** ([Secrets](secrets.md)).
- **Dependencies stay current.** Ruby, Rails and gems are kept on supported versions ([Latest Rails](latest-rails.md)).
- **Decisions are recorded.** A security-relevant decision goes into an ADR in the repo's `docs/adr/`.
