# /to-tickets by hand

Split a spec or a plan into tickets that can be built one at a time, each saying which others must come first.

**You start from** a spec, a plan or a ticket too big for one branch. **You end with** its tickets in the tracker, linked to it, with their blocking relations, labelled `ready-for-agent`.

## 1. Read

Read the spec with its comments, the code it touches, and its `GLOSSARY.md` and ADRs. Ask yourself whether a small tidy-up first would make the rest easy: if so, it is the first ticket.

## 2. Draft the slices

Each ticket is a **vertical slice**: a thin but complete path through everything it needs (database, model, API, screen, tests), so that when it is done there is something to show.

- Not "add the tables", "add the endpoints", "add the screens": those are layers, and nothing works until the last one is done.
- But "a user sees the empty order list", "a user creates an order with one line", "an order without lines is refused".

A ticket is the right size when one person can build it, review it and merge it without losing the thread: about a day. If its title needs an "and", split it.

For each ticket write which others must be done **before it can start**. Put only real blockers: the fewer there are, the more tickets can go on side by side.

**One change everywhere** (renaming a column or a method used in many places) can't be sliced this way. Do it in three steps, each one green:

1. **expand:** add the new form next to the old one;
2. **migrate:** move the callers, in batches (one folder, one app), one ticket per batch, each blocked by the first;
3. **contract:** remove the old form, blocked by every batch.

If the change is in an ATOM used by several apps, the batches are the apps. `thecore-workspace status` shows the Workspace's apps, and `thecore-workspace test <gem>` checks the linked ones.

## 3. Show the list

Before you create anything, show the numbered list to whoever knows the work: title, blocked by, what it delivers. Ask:

- are the tickets too big or too small?
- is every blocker a real one?
- should some be merged or split?

Change it until they agree. If you work alone, leave it for an hour and read it again.

## 4. Create the tickets

Create them in the tracker, **blockers first**, so that the later ones can refer to them. Each one:

```markdown
## Parent

<title and reference of the spec>

## What to build

What works when this ticket is done, as its user sees it.

## Acceptance criteria

- [ ] something that can be checked
- [ ] something else that can be checked

## Blocked by

- <reference>, or "None (can start immediately)"
```

Then:

1. Make each one a child of the spec, where the tracker has child tickets (sub-issues on GitHub, child items on GitLab).
2. Set the blocking relations in the tracker itself when it has them (Relationships on GitHub, linked items on GitLab), and then leave out the "Blocked by" section. Otherwise keep the section.
3. Label each one `ready-for-agent`, or `ready-for-human` if it needs something only a particular person can do or give.

As in the spec, leave out file paths and code. Don't close or change the spec: it closes when its tickets are done.

## 5. Go on

Take any ticket whose blockers are all closed, with [/implement by hand](implement.md), or build them all together with [/implement-spec by hand](implement-spec.md).

The skill this page follows: [to-tickets](https://github.com/mattpocock/skills/blob/main/skills/engineering/to-tickets/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
