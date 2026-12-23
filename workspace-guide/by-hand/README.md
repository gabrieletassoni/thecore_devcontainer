# By hand

Every skill flow an agent runs has a page here with the same steps done without AI: the same artifacts (where tickets and specs go, the branch, the merge request, the review) and the same `thecore-workspace` commands. Following a page by hand gives the same result as running the skill.

Which one to use:

- An idea too big or too foggy to plan at once: [/wayfinder](wayfinder.md).
- A request or a report that just arrived in the tracker: [/triage](triage.md).
- A feature you understand well enough to describe: [/to-spec](to-spec.md).
- A spec to split into tickets: [/to-tickets](to-tickets.md).
- One ticket to build: [/implement](implement.md), which uses [/tdd](tdd.md) and [/code-review](code-review.md).
- A whole spec, with its tickets, to build: [/implement-spec](implement-spec.md).
- Something broken or slow, and you don't know why: [/diagnosing-bugs](diagnosing-bugs.md).

In every page:

- **The tracker** is where your Workspace keeps its tickets and specs, in the Tracker section of your [WORKSPACE.md](../../../WORKSPACE.md), which also says how its labels are called if the names used here differ. A spec is a ticket too.
- **`release/N`** is your Workspace's release line, `release/3` for Thecore 3.
- **A merge request** is a pull request on GitHub.
- **Read first** the `GLOSSARY.md` and `docs/adr/` of the repo you work in and of the Workspace: use their terms, and don't undo a recorded decision without saying so.

What happens after the merge is in [Releasing](../releasing/README.md).

Back to [the guide's index](../README.md).
