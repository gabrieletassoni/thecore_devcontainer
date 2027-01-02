# Create a host app

## 1. Before you start

- Log in to the forge ([Open a Workspace](../start/open-a-workspace.md#3-log-in-once)).
- Choose the name: lowercase letters, digits, `-` and `_`, starting with a letter. It becomes the folder, the repo and the databases' name.
- Know where the repo goes. If the Forge section of your [WORKSPACE.md](../../../WORKSPACE.md) has its `URL:` line, you don't have to say it again.

## 2. Create it

Anywhere in the Workspace:

```bash
thecore-workspace add-app --new <app>
```

Options, when the defaults are not right:

- `--forge github --owner <owner>` (or `gitlab`): put the repo somewhere else.
- `--public`: make the repo public. It is private otherwise.
- `--licence <SPDX id>`: the licence of the app's own code. If you don't say, it is `proprietary` for a private app and `MIT` for a public one.

It takes a few minutes, and in one go it:

1. generates a Rails app with Thecore's gems, installed and configured, on the Rails version the Workspace's container has;
2. gives it the full CI, all blocking ([Full CI](../rules/full-ci.md));
3. makes the first commit, on `release/N`;
4. creates the repo on the forge, pushes, and sets it up ([What the forge gets](forge-setup.md));
5. adds it to the Workspace, as `apps/<app>`, and creates its databases.

## 3. First steps in it

```bash
thecore-workspace sync            # pushes the umbrella's commit
cd apps/<app>
bin/rails db:prepare
bin/rails test
bin/rails thecore:db:seed
bin/rails server
```

`db:prepare` writes `db/schema.rb`: commit it with your first change, on its ticket's branch. More on running it is in [Working on a host app](../daily-work/host-app.md).

Then:

- **Save `config/master.key`** where your team keeps the app's secrets. It opens the app's encrypted credentials, it exists only in your folder, and it is never committed ([Secrets](../rules/secrets.md)).
- **Look at the first pipeline** on the forge. It must be green.
- **Fill in the app's `CLAUDE.md`**: what the app is, in two sentences, and what is peculiar to it ([A repo's own CLAUDE.md](../rules/repo-claude-md.md)).
- **Add it to `WORKSPACE.md`**, in the Repos section.
- **Set up its releases** when you need them: the generated CI only checks. On GitLab a Maintainer [adds the release file](../maintaining/release-mechanism.md#move-a-host-app-to-the-release-file) to it; on GitHub releases of host apps are not available yet ([Releasing a host app](../releasing/host-app-release.md#before-you-start-does-this-app-release-this-way)).

## If it fails

- **While generating:** nothing is left behind. Fix what the message says and run it again.
- **While setting up the forge:** the app is generated and kept in `apps/<app>`, but it is not in the Workspace yet. Fix the cause, delete the folder, and the repo on the forge if it was created, then run the command again.
- **At the databases:** the app is in the Workspace. Run `thecore-workspace db create apps/<app>`.

Back to [Creating](README.md).
