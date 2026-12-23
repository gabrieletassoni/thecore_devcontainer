# Secrets

- **Secrets never live in git.** No password, token, private key, certificate key or connection string with credentials is ever committed, in any repo, branch or file, including examples and tests.
- **Where they live instead.** In the forge's masked CI/CD variables, or in a gitignored local file (such as `.devcontainer/.env`). Production secrets live on the server that uses them.
- **Keep the task simple.** Moving a secret out of git never makes the task harder: publishing a gem, for example, stays one command.
- **A found secret is removed and the history rewritten.** The secret is moved out as above, and the repo's history is rewritten to purge it from every commit. Forks and clones are re-synced after the rewrite.
- **Scanners stop new ones.** Secret detection runs in every pipeline and blocks it, together with the forge's own secret scanning and push protection. A secret push blocked by the forge is never bypassed: remove the secret instead.
- **Test credentials** are generated at runtime or come from services that need none (the Workspace's Postgres trusts only its own network and publishes no port).
