# Tickets

Where your tickets live, how to reach them and how their labels are called is in the Tracker section of your [WORKSPACE.md](../../../WORKSPACE.md). It may be the forge's own issues or another tool: this guide works the same with any, and calls it **the tracker**. A repo may also be public and keep its own tickets: its `CLAUDE.md` says so.

Every change starts from a ticket, because its id names the branch (`feature/<ticket>`) and goes in the commits.

## What to do with it

| You have | Follow |
| --- | --- |
| a request or a bug report nobody has looked at yet | [/triage by hand](../by-hand/triage.md) |
| a ticket ready to build | [/implement by hand](../by-hand/implement.md) |
| a bug whose cause you don't know | [/diagnosing-bugs by hand](../by-hand/diagnosing-bugs.md) |
| an idea for a feature | [/to-spec by hand](../by-hand/to-spec.md), then [/to-tickets by hand](../by-hand/to-tickets.md) |
| a spec with its tickets | [/implement-spec by hand](../by-hand/implement-spec.md) |

## In which repo

A ticket about a screen or a rule of one product is usually a change in its host app. If several apps need it, it belongs in an ATOM. Then the ATOM is changed, tried and released first, and each app takes the new version with its own ticket.

Write a ticket for whoever will read it: a problem found while you work on something else gets its own ticket, not a line in your merge request. In a public repo's ticket, commit or merge request, never write what only `WORKSPACE.md` should hold, such as customers, private servers or links to a private tracker.

Next: [Releasing](../releasing/README.md), from the ticket's branch to a release. Back to [Daily work](README.md).
