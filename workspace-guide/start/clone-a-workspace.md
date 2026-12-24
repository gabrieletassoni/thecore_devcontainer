# Clone a Workspace

Your team already has a Workspace. Its umbrella repo records the host apps, ATOMs and companions as git submodules, and you check out only those you need.

## 1. Clone the umbrella

On your machine, with the address from your team or the forge:

```bash
git clone <umbrella's URL> my-workspace
cd my-workspace
```

An SSH address (`git@...`) needs a key: [SSH keys](../annexes/ssh-keys.md). If you have several GitHub accounts, clone in the folder of the right one: [Several GitHub accounts](../annexes/github-accounts.md).

Keep the folder's name equal to the Workspace's. The folders under `apps/`, `atoms/` and `companions/` are there, and empty.

## 2. Open it

[Open the Workspace](open-a-workspace.md) and log in to the forge as described there. The next commands run in its terminal.

## 3. Check out the repos you need

```bash
thecore-workspace status                              # everything the Workspace has
git submodule update --init apps/<app>                # one host app
git submodule update --init atoms/<gem> atoms/<other> # some ATOMs
thecore-workspace sync                                # puts them on release/N, at its tip
```

One host app alone is enough to work on it: its ATOMs come from the gem server like any other gem. Check out an ATOM only when you want to change it or try it locally. You can add a repo later with the same commands, and `thecore-workspace` leaves alone the ones you did not check out.

Don't use `git clone --recurse-submodules`, unless you do want everything.

## 4. Prepare each one

For a host app:

```bash
cd apps/<app>
bundle install
thecore-workspace db create
bin/rails db:prepare
bin/rails test
```

For an ATOM:

```bash
cd atoms/<gem>
bundle install
thecore-workspace db create
bundle exec rake test
```

The gems go inside the container, so after a [rebuild](open-a-workspace.md#5-stop-and-rebuild) run `bundle install` again. To keep them in the repo's folder instead, as `add-app` does for the person who adds an app, run this once before `bundle install`:

```bash
bundle config set --local path vendor/bundle
echo "/vendor/bundle/" >> "$(git rev-parse --git-path info/exclude)"
```

An app's `config/master.key` is not in git: if the app needs its encrypted credentials, ask for the file where your team keeps the app's secrets.

Next: [Daily work](../daily-work/README.md). Back to [Start](README.md).
