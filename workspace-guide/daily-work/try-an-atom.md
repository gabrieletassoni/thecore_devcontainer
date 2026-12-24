# Trying an ATOM change

A host app normally runs on the published version of each ATOM. **Linking** makes it run on the copy in `atoms/<gem>` instead, so you can try a change in your real apps before you release it. The app's `Gemfile` and `Gemfile.lock` are never touched.

Work in the ATOM's own checkout, `atoms/<gem>`, on a ticket's branch ([From a ticket to release/N](../releasing/ticket-to-merge.md)). The commands below run anywhere in the Workspace.

## 1. Link

```bash
thecore-workspace link <gem>                  # in every app that uses it, also through another gem
thecore-workspace link <gem> --app <app>      # in one app only
```

`--app` is needed when no app uses the ATOM yet, a new one for example. It also takes a worktree, `--app worktrees/<folder>`. To try several ATOMs together, name them all; the ones linked before stay linked.

## 2. Try

Run the app as usual. A running server picks up a changed model or controller; restart it after a change to an initializer, a gemspec or the files under `lib/`.

You can always tell that an app is linked:

- every `bundle` and `rails` command starts with a line `... is LINKED to local ATOMs: <gem> ...`;
- in the app's folder, the terminal's prompt shows `linked`;
- `thecore-workspace status` lists it, `linked: <gem>`.

If you change the app's `Gemfile`, or pull a new `Gemfile.lock`, run the same `link` again so that it takes the change over.

## 3. Test

```bash
thecore-workspace test <gem>
```

It runs the ATOM's suite, then the suite of each app linked to it, all of them even if one fails, and ends with one line for each:

```
=== Summary ===
atoms/order_notes  passed
apps/shop-front    passed
```

The command fails if any of them fails. An app that is not linked is not tested, because it would test the published version.

## 4. Unlink

```bash
thecore-workspace unlink <gem>
thecore-workspace status        # ends with "No app is linked to a local ATOM."
```

Unlink when you are done, and always before you release the ATOM or the app. The app is back on its own `Gemfile.lock`.

## If link refuses

- **`no app uses <gem>`**: name the app with `--app`.
- **`bundle install failed`**: Bundler's message is just above. Usually the ATOM's version in `lib/<gem>/version.rb` is not one the app accepts, or the ATOM now needs a gem the app's versions exclude. The app is left as it was.

## Then release

Linking publishes nothing, and other people's apps don't see your change. When the ticket is merged, the change reaches the apps with the ATOM's next release: [Releasing a gem](../releasing/gem-release.md).

Next: [Tickets](tickets.md). Back to [Daily work](README.md).
