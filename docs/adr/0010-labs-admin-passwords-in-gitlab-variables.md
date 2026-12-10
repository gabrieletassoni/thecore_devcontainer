# Labs admin passwords live in GitLab CI/CD variables, written by the deploy

**Status**: accepted

The Labs backends (every installation `docker-deploy.sh` reaches with `TARGETENV=dev`, i.e. through a host app's `docker_dev_host` targets: 11 backends on the Labs host in December 2026) are tested by colleagues who need the Initial administrator's password. Bancolini has no company password manager yet, and passing a file around in chat is what we want to stop. On 2026-12-05 the passwords were rotated off the committed `ADMIN_PASSWORD` values (MyApp backend, private ticket 6592) and lived only in the databases and a local file; private ticket 6629.

Bancolini's GitLab is 19.6 CE on the Free plan: its native secrets manager is not available, so CI/CD variables are the place.

**Decision**: each Labs installation's password is a CI/CD variable of the GitLab group `installations/labs`, a group with no projects, so no pipeline inherits it. Its Owners (inherited from `installations`, where the four members have the Owner role) read it under *Settings → CI/CD → Variables*: a group's CI/CD variables are readable by Owners only, in the UI and in the API.

- Key `LABS_ADMIN_PASSWORD_<COMPOSE_PROJECT_NAME>`, upper case, `-` turned into `_`. Masked, not hidden (a hidden value can't be read back by anyone), not protected, raw. Its description names the backend URL and the admin's email.
- The Initial administrator is the **lowest-id admin** of the database. On every Labs backend in December 2026 that was id 1, `admin@example.com` almost everywhere: older seeds never used `admin@${BASE_DOMAIN}`, and the current seed never runs again on a database that has an admin.
- `docker-deploy.sh` runs `scripts/labs-admin-credentials.sh <customer env>` after each customer's `docker compose up`, only when `TARGETENV=dev`. The variable already there: nothing changes. Missing: the script waits for the backend to be healthy (a new database seeds its admin first), generates 32 characters from `[A-Za-z0-9._-]` with an upper, a lower, a digit and a symbol (the `User` model's rule, and characters GitLab can mask), **creates the variable first**, then sets the password with `rails runner` in the backend container, the value on stdin, saving without validations as the seed does (an unrelated invalid field of an old record must not block it). If setting it fails, the variable is deleted again and the deploy fails, so GitLab never holds a password that is not in effect.
- The script writes with `LABS_CREDENTIALS_TOKEN`, a group access token of `installations/labs` (Owner, scope `api`, one year: a Maintainer token gets 403 on the group's variables, private ticket 6919), kept as a masked, hidden, protected variable of the GitLab group that holds the backend repositories (`dev/example/backend`). Without it a Labs deploy fails before deploying any customer (`docker-deploy.sh` exits 4): storing the password is mandatory there.

## Consequences

- The deploy never rotates a password whose variable exists. To rotate one, delete its variable and redeploy (or run the script by hand with the same environment).
- A password changed by hand in the application no longer matches its variable: change it by deleting the variable and redeploying instead.
- Every Owner of `installations` can read every Labs password; GitLab keeps no log of who read a value. This is a stopgap until there is a password manager.
- The token expires after a year and must be renewed (an private tracker task carries the date). Every Labs deploy asks GitLab for its variable, so once the token expires every Labs deploy fails, not only new installations.
- Protected, the token reaches only pipelines of protected branches (`release/3`); a Labs deploy from another branch fails.
- Customer installations (`docker_host`, no `TARGETENV`) are never touched.
- The script knows the app's `User` model (`admin`, `password`, `password_confirmation`), as thecore_auth_commons defines it for every Thecore app. A backend without a healthcheck, an env file without `COMPOSE_PROJECT_NAME`, `BE_SUBDOMAIN` or `BASE_DOMAIN`, or an unreachable GitLab fails the deploy at once, saying why.
- Initial load (2026-12-06): the 11 Labs backends were rotated by running this script by hand, and each variable was checked against `valid_password?`.
- Covered by `test/labs-admin-credentials.sh`.
