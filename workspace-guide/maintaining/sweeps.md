# Workspace-wide changes

Some changes must reach every repo: a new Rails or Ruby, a new convention, a security fix in a gem they all use. Such a **sweep** is done in one go, one merge request per repo ([Batched releases](../rules/batched-releases.md)). The recipe is always this one; the example is a new Rails ([Latest Rails](../rules/latest-rails.md)).

## 1. Start green

Everything checked out, up to date, and passing:

```bash
git submodule update --init atoms/<gem>     # each one that status shows as "not initialised"
thecore-workspace sync
thecore-workspace status                    # all "up to date", nothing linked
thecore-workspace test --all
```

`test --all` runs the suite of every ATOM and every app, goes on when one fails, and ends with one line for each. Fix what is red now, or you will not know what the sweep broke. It can take long: run it while you do something else.

If the change also moves the container, as a new Ruby or Rails does, [update the Workspace](update.md) first.

## 2. One ticket, one branch in each repo

Open one ticket for the sweep, or one for each repo if your tracker keeps them apart. Then, at the Workspace's root:

```bash
for repo in atoms/* apps/*; do
  git -C "$repo" switch --no-track -c feature/<ticket> origin/release/N
done
```

Use the checkouts and not worktrees, because `test --all` tests the checkouts.

## 3. Change one of each kind first

Do one ATOM and one app completely, to learn what the change really takes. Write it on the ticket, step by step. Then repeat it in the others.

ATOMs come first, because the apps depend on them:

1. **In each ATOM:** make the change (for Rails, the limits in the gemspec), `bundle update <gem>`, and fix its suite.
2. **In each app:** make the change (for Rails, the `Gemfile`), `bundle update <gem> --conservative`, and fix its suite.
3. **If an app can't take the change** until an ATOM does, because Bundler finds no version that fits, [link](../daily-work/try-an-atom.md) that ATOM's checkout into the app and go on.

## 4. Test everything

```bash
thecore-workspace test --all
```

Repeat until the summary is all `passed`. A linked app is tested on the linked ATOMs, any other on its own `Gemfile.lock`, so save the new lock before you run it.

## 5. Merge and release, ATOMs first

1. `thecore-workspace unlink <gem>...`, until `status` says that nothing is linked.
2. Merge the ATOMs' requests ([From a ticket to release/N](../releasing/ticket-to-merge.md)), and release the ATOMs the apps wait for ([Releasing a gem](../releasing/gem-release.md)), first those the others depend on.
3. In each app take the new versions, `bundle update <gem> --conservative`, then merge its request.
4. The apps go to their users with their next release. A security fix does not wait for it.

An app that can't take part now is not forgotten: it gets its own ticket, and an ADR if the rule asks for one.

## 6. Finish

```bash
thecore-workspace sync
thecore-workspace status
```

Every line says `up to date`, and the sweep is over. If the change should also hold for new apps and ATOMs, it must reach their generator too: open a ticket on [thecore_generators](https://github.com/gabrieletassoni/thecore_generators).

Back to [Maintaining](README.md).
