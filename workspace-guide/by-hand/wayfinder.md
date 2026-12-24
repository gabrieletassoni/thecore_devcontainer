# /wayfinder by hand

Plan something too big to hold in your head: write down where you want to arrive, list the decisions to take on the way, and take them one at a time.

**You start from** a large and vague idea. **You end with** a **map**: a ticket with every decision taken, each explained in its own ticket, and nothing left to decide. Then the work can be described and built.

The map is for deciding, not for doing. If you feel like starting to build, that part is probably already clear: hand it on.

## The pieces

- **The map:** one ticket, labelled `wayfinder:map`. It is an index: one line per decision, with a link.
- **Decision tickets:** children of the map, each holding one question. They carry one of these labels, and none of the [triage](triage.md) ones:

| Label | What it is | How it is settled |
| --- | --- | --- |
| `wayfinder:grilling` | a choice to discuss, the usual case | a conversation with whoever decides |
| `wayfinder:research` | a fact to find in documentation or in someone else's system | reading, then a written answer; the choice that depends on it is a ticket of its own, blocked by this one |
| `wayfinder:prototype` | "how should it look" or "how should it behave" | a rough thing to react to, thrown away afterwards |
| `wayfinder:task` | something to do before a choice is possible: an account, an access, some data | doing it, and writing down the result |

- **Fog:** what you know you will have to decide but can't yet put as a precise question. It stays as a line on the map until it is clear enough to become a ticket.

In the text, call tickets by their title, with the link on it, not by their number alone.

## Draw the map

1. **Name the destination.** With whoever wants the thing, write in one or two lines what you will have at the end: a spec, a decision, a migration done. It fixes what is in and what is out, so do it before anything else.
2. **Look around, wide and not deep.** List every open decision you can see, over the whole subject, and what could be started now. If everything is already clear, you need no map: go to [/to-spec by hand](to-spec.md).
3. **Create the map:**

```markdown
## Destination

<one or two lines>

## Notes

<the domain, what to read first, preferences that hold for all the work>

## Decisions so far

## Not yet specified

- <the fog: one line for each thing you can't yet ask precisely>

## Out of scope

- <what you decided not to do here, and why>
```

4. **Create the tickets** for the questions you can already ask precisely, as children of the map. The body is only the question:

```markdown
## Question

<what must be decided or found out>
```

5. **Then set what blocks what,** with the tracker's own blocking relation if it has one, otherwise with a "Blocked by" line. The open tickets with no open blocker and nobody assigned are the **frontier**.

Stop here for the day. Research can start at once, because it needs nobody's decision.

## Work through the map

One ticket at a time:

1. Read the map, not every ticket. Take a ticket from the frontier, and **assign it to yourself first**, so that nobody else takes it.
2. Read its question and the closed tickets it depends on.
3. Settle it the way its label says. For a choice, prepare the questions you can ask now, each with the answer you recommend; ask them together, wait for the answers, then ask the ones they open. Facts you look up yourself. **Choices belong to whoever decides:** don't answer in their place.
4. Write the answer as a comment on the ticket: what was decided, why, and what was rejected. Close it.
5. Add one line under "Decisions so far" on the map: the ticket's title, with its link, and the answer in a few words. The detail stays in the ticket.
6. Bring the map up to date:
   - open the tickets for new questions;
   - turn the fog that has become clear into tickets, and delete its line;
   - correct or close the tickets that the answer makes wrong or useless;
   - close a ticket that turns out to be beyond the destination, and give it a line under "Out of scope" instead of "Decisions so far".

Findings, notes and prototypes go on a throwaway branch (`research/<name>`), pushed and linked from the ticket, never merged. To try an idea on real code, use a worktree with its own databases (`thecore-workspace db create`), and remove both afterwards (`thecore-workspace db prune`).

## Finish

The map is done when no ticket is open and "Not yet specified" is empty. If only fog is left, go through it with whoever decides: each line becomes a ticket or goes out of scope.

Then close the map and hand it on. Usually it becomes one spec or more ([/to-spec by hand](to-spec.md)), and those become tickets ([/to-tickets by hand](to-tickets.md)). A lasting decision about one repo also goes into an ADR in its `docs/adr/`.

The skill this page follows: [wayfinder](https://github.com/mattpocock/skills/blob/main/skills/engineering/wayfinder/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
