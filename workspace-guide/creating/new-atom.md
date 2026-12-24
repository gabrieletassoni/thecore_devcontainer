# Create an ATOM

Make an ATOM when more than one host app needs the same behaviour. If only one does, keep it in the app.

## 1. Before you start

As for [a host app](new-app.md#1-before-you-start), with two differences:

- The name is also the gem's name, so `-` becomes `_`.
- Decide whether it is public or private, because that decides where its gem is published: rubygems.org, or the private gem server of the Gem servers section of your [WORKSPACE.md](../../../WORKSPACE.md), on a line of its own, `URL: https://<gem server>`. Without that line a private ATOM is refused, so that it never ends up on rubygems.org by mistake.

## 2. Create it

```bash
thecore-workspace add-atom --new <gem> --summary "<one line>"             # private
thecore-workspace add-atom --new <gem> --summary "<one line>" --public    # public
```

If it builds on other Thecore ATOMs, for example to extend the admin, name them now:

```bash
thecore-workspace add-atom --new <gem> --summary "<one line>" --with thecore_ui_rails_admin,thecore_settings
```

They become dependencies in the gemspec, and the small test app gets the pieces they need. A dependency you add to the gemspec afterwards does not bring those pieces, and the test app may not start. The versions are the ones your host app uses, from its `Gemfile.lock`, so the app must already have those ATOMs. If the Workspace has more than one app, say which: `--versions-from <app>`. The app itself is not changed.

`--description`, `--forge` and `--owner` are there too. It generates the gem with its small test app, gives it the full CI, creates and sets up the repo on the forge, and adds it to the Workspace as `atoms/<gem>`.

## 3. First steps in it

```bash
thecore-workspace sync                      # pushes the umbrella's commit
cd atoms/<gem>
bundle install
(cd test/dummy && bin/rails db:prepare)
bundle exec rake test
```

Then:

- **Give the repo the gem server's API key,** as a CI secret on the forge. The ATOM's CI file names it: on GitHub it is what follows `secrets.` at the end of `.github/workflows/gempush.yml`, set with `gh secret set <NAME>`; on GitLab it is the variable that the job `atom-ci-publish` of the ATOM CI line, which the file includes, gives to `GEM_HOST_API_KEY`: add it, masked, to the project or its group. Until it is there, the first pipeline is red at its last step, the publication, and only there.
- **Commit `test/dummy/db/schema.rb`** as soon as the ATOM has migrations, and again each time you add one. `bin/rails db:migrate` in `test/dummy` writes it. The pipeline starts from an empty database and fills it from this file: without it, the tests that use your tables fail there, even when they pass on your machine.
- **Fill in its `CLAUDE.md`**, and its line in the Repos section of `WORKSPACE.md`.

The generated version, `0.1.0`, is published by that first green pipeline. For the next ones see [Releasing a gem](../releasing/gem-release.md).

## 4. Use it in an app

While you write it, link it: the app needs no published version.

```bash
thecore-workspace link <gem> --app <app>
```

Once a version is published, add it to the app for good: [Add what already exists](add-existing.md#an-atom), with `--app`.

If the command fails, it is as for a host app: [If it fails](new-app.md#if-it-fails).

Back to [Creating](README.md).
