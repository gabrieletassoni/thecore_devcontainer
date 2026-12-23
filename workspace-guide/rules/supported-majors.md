# Supported majors

- **The current major** is the newest `release/N`. It gets every change: features, fixes and security fixes.
- **Previous majors get security fixes only.** When `release/N+1` starts, `release/N` keeps receiving security fixes, and nothing else, for as long as a customer still uses it.
- **Minimum support period:** to be added when the legal answer on the EU Cyber Resilience Act's support period arrives. Until then, a previous major is supported as long as a customer uses it.
- A security fix lands first on the current major, then on every supported previous major, each through its own merge request into that major's `release/N`, released from its own tag.

See also [CRA and security by design](cra-and-security-by-design.md).
