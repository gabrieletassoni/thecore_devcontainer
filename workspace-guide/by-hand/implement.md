# /implement by hand

Take one ticket and turn it into a merged change.

**You start from** a ticket marked `ready-for-agent` or `ready-for-human`. The first only means that it is described completely: you can take it without being an agent. **You end with** one `feature/<ticket>` branch, reviewed, and one merge request merged into `release/N`.

## 1. Read

1. Read the whole ticket, its comments, and the spec it belongs to. If a triage comment holds a brief, the brief is what counts, not the original text.
2. Check that every ticket that blocks it is closed. If not, take one of those instead.
3. If something is unclear, ask in the ticket now. Don't guess and explain later.
4. Assign the ticket to yourself.

## 2. Branch

Create `feature/<ticket>` from `release/N` in the repo to change, or a worktree if you have other tickets open. The commands are in [From a ticket to release/N](../releasing/ticket-to-merge.md#2-create-the-branch). A new worktree needs its databases: `thecore-workspace db create`.

If the ticket needs changes in an ATOM and in an app, that is one branch and one merge request in each repo. The ATOM goes first, and the app takes its published version afterwards ([Releasing a gem](../releasing/gem-release.md)). While you work, try them together with `thecore-workspace link <gem> --app <app>`.

## 3. Build it, test first

Work through the acceptance criteria with [/tdd by hand](tdd.md), at the seams the spec names. While you work:

- run the test file you are in often, and rubocop now and then;
- commit each finished step, with its tests ([Commits and version bumps](../releasing/commits-and-versions.md));
- if you find other work to do, open a ticket for it. Don't widen this one.

## 4. Update the docs

A change in behaviour also changes what describes it, in the same branch: the README, the repo's `CLAUDE.md` or `docs/`, a term in `GLOSSARY.md`, an ADR in `docs/adr/` for a decision that was hard to make or would surprise the next reader.

## 5. Run everything once

```bash
bin/rails test                    # in an ATOM: bundle exec rake test
bundle exec rubocop
thecore-workspace test <gem>      # when the change is in an ATOM: its suite and the linked apps'
```

Then go back to the ticket and check each acceptance criterion by hand, in the running app where it has a screen.

## 6. Review

Commit everything, then follow [/code-review by hand](code-review.md) from `origin/release/N`. Commit the fixes on top.

## 7. Merge request, pipeline, merge

Push, open the merge request, wait for the green pipeline, merge, close the ticket and clean up: [From a ticket to release/N](../releasing/ticket-to-merge.md#4-check-locally-then-push), from step 4 to the end. Unlink any ATOM you linked, and check with `thecore-workspace status`.

The skill this page follows: [implement](https://github.com/mattpocock/skills/blob/main/skills/engineering/implement/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
