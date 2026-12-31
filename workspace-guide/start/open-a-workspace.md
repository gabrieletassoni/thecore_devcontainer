# Open a Workspace

## 1. Open it

**With VS Code:** open the Workspace's folder, never one of the apps inside it, and choose **Reopen in Container** when it asks, or run **Dev Containers: Reopen in Container** from the command palette. The first time it downloads and builds the container, which takes some minutes. Then every terminal you open in VS Code is a terminal of the Workspace.

**Without VS Code:** install the [Dev Containers CLI](https://containers.dev/supporting#devcontainer-cli) (it needs Node on your machine) and, in the Workspace's folder:

```bash
devcontainer up --workspace-folder .
devcontainer exec --workspace-folder . bash
```

There is one container for the whole Workspace, not one for each app.

## 2. What is inside

- **You.** The same user name, the same home and the same file ownership as on your machine.
- **The same paths.** The Workspace is at the path it has on your machine, so a path you copy from one side works on the other.
- **Your logins.** `~/.ssh` and `~/.config/git` (both read-only), `~/.config/gh`, `~/.config/glab-cli`, `~/.odooly`, `~/.docker/config.json` and Claude Code's files are the ones of your machine.
- **Postgres,** already running and shared by all the apps, with nothing to configure: [Databases](../daily-work/databases.md).
- **The tools:** Ruby, Rails, Node, `gh`, `glab`, `odooly`, the Docker CLI on your machine's Docker, the usual terminal tools, and `thecore-workspace`.
- **The editor's extensions,** Thecore's included, with VS Code. In another editor, or for another version: [The VS Code extension by hand](../annexes/vscode-extension.md).

Check it:

```bash
whoami                      # you
psql -l                     # the databases
thecore-workspace help      # every command, by intent
thecore-workspace status    # the apps, ATOMs and companions
```

`thecore-workspace help <command>` explains one command in full; the [reference](../reference/README.md) has the same text.

## 3. Log in once

In the Workspace's terminal, for the forge you use:

```bash
gh auth login --scopes workflow               # GitHub
glab auth login --hostname <gitlab host>      # GitLab
```

The `workflow` permission lets git push the CI files of a GitHub repo. The login is saved in the folders of your machine listed above, so it survives a rebuild and is shared by all your Workspaces. If you were already logged in on your machine but not here, the machine keeps the token in its keyring, which the container can't read: log in here too. With more than one account on GitHub, log in once for each: [gh with several accounts](../annexes/github-accounts.md#7-gh-with-several-accounts).

If your Workspace's tracker is Odoo (the Tracker section of `WORKSPACE.md` says so), write your login once in `~/.odooly/odooly.ini`, in the container or on your machine: it is the same file. Make an API key in your Odoo profile and put it there:

```ini
[<environment>]
server = https://<odoo host>/jsonrpc
database = <database>
username = <your login>
api_key = <your API key>
```

From Odoo 19 on, leave `/jsonrpc` out of the address. Then `chmod 600 ~/.odooly/odooly.ini`, and check it with `odooly -c ~/.odooly/odooly.ini --env <environment>`: it opens a console, which Ctrl+D closes. The key is a [secret](../rules/secrets.md): never commit it.

## 4. Let git push

With VS Code, git inside the container already has your name, your email and your machine's credentials. Without it, or if git asks for a password, run these; run them again after a rebuild, because they are kept in the container:

```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
gh auth setup-git                                                                         # GitHub
git config --global credential.https://<gitlab host>.helper '!glab auth git-credential'   # GitLab
```

The repos `thecore-workspace` creates have HTTPS addresses. If you use SSH keys instead, tell git once: `git config --global url."git@<forge host>:".insteadOf "https://<forge host>/"`. The key and its passphrase in the container: [SSH keys](../annexes/ssh-keys.md#5-in-the-container).

## 5. Stop and rebuild

Closing VS Code stops the containers. Files, databases and logins stay.

**Rebuild** when the container's definition changes, after an [update](../maintaining/update.md) for example: **Dev Containers: Rebuild Container** in VS Code, or on your machine:

```bash
devcontainer up --workspace-folder . --remove-existing-container
```

The Workspace's files and databases stay. What you installed by hand in the container goes.

## 6. Add to the container

Never change `.devcontainer/`: every update rewrites it. Three files are there for this, and need a rebuild after a change:

- **A Debian package:** add its name to `WORKSPACE.packages`, one per line.
- **A service, a mount, an environment variable:** add it to `WORKSPACE.compose.yml`, in the form of the example inside it. The Rails container is called `app`.
- **A password or token,** never in those two, which are committed ([Secrets](../rules/secrets.md)): put the value in `.devcontainer/.env`, which git ignores and updates keep, and pass it on by name.

For example, the login of a private gem server named in the Gem servers section of your [WORKSPACE.md](../../../WORKSPACE.md). Bundler reads it from a variable named after the server, with `__` for each dot and `___` for each dash; for `gems.example.com`, in `WORKSPACE.compose.yml`:

```yaml
services:
  app:
    environment:
      BUNDLE_GEMS__EXAMPLE__COM: ${BUNDLE_GEMS__EXAMPLE__COM:-}
```

and in `.devcontainer/.env`, each developer with their own:

```
BUNDLE_GEMS__EXAMPLE__COM=user:password
```

Next: [The layout](layout.md). Back to [Start](README.md).
