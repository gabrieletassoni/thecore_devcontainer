# Add what already exists

A repo is added to the Workspace once, by one person. The others then [check it out](../start/clone-a-workspace.md#3-check-out-the-repos-you-need).

## A host app

```bash
thecore-workspace add-app <the repo's URL>
```

The repo must have the branch `release/N` of your Workspace's major. The command checks it out in `apps/<repo name>`, tells Bundler to keep its gems there, records it in the umbrella with a commit, and creates its two databases. Then:

```bash
thecore-workspace sync        # pushes the umbrella's commit
cd apps/<app>
bundle install
bin/rails db:prepare
bin/rails test
```

If the app needs encrypted credentials, put its `config/master.key` in place: it is not in git.

An app that has never been in a Workspace may still have its own `config/database.yml`. Replace it with the standard one, which names the databases after the folder, on a branch and with a merge request like any change:

```bash
cp /usr/share/thecore/workspace-template/rails/database.yml config/database.yml
```

## An ATOM

```bash
thecore-workspace add-atom <the repo's URL>
```

It does the same in `atoms/<repo name>`, one copy for all the apps. You need it to change the ATOM, not to use it: an app gets its ATOMs from the gem server.

To make an app use an ATOM it does not use yet, name the app. This works also when the ATOM is already in the Workspace:

```bash
thecore-workspace add-atom <the repo's URL> --app <app>     # --app again for a second one
cd apps/<app>
bundle install
git add Gemfile Gemfile.lock
git commit
```

It writes the `gem` line in the app's `Gemfile` in the form the pipeline accepts, for a private ATOM inside the block of its gem server. Do it on a ticket's branch. The ATOM must be published: before that, [link it](../daily-work/try-an-atom.md).

## A companion

```bash
thecore-workspace add-companion <the repo's URL>
```

A companion is any other repo you want next to your apps: a frontend, an installer, one of Thecore's own tools. It goes in `companions/<repo name>` and follows its default branch. It gets no databases and no Bundler settings.

## After adding

Write one line about the repo in the Repos section of your [WORKSPACE.md](../../../WORKSPACE.md), commit and push it in the umbrella.

To take a repo out of the Workspace, remove its submodule. The repo itself stays on the forge:

```bash
git rm apps/<app>
git commit -m "chore(workspace): remove app <app>"
git push
rm -rf .git/modules/apps/<app>     # its local history: check first that nothing was left unpushed
thecore-workspace db prune
```

Back to [Creating](README.md).
