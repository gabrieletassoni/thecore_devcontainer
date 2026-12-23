# /to-spec by hand

Write down what is to be built, and why, so that someone who was not in the discussion can build it.

**You start from** something already discussed and decided. **You end with** one spec in the tracker, labelled `ready-for-agent`.

If you can't yet answer the questions below, you are not ready for a spec. For a few open questions, settle them with whoever decides, one round at a time: list every question you can ask now, each with the answer you recommend, and ask the next ones only after the answers. For many, use [/wayfinder by hand](wayfinder.md).

## 1. Look at the code

Read the part of the code the feature touches, its `GLOSSARY.md` and its ADRs. Use the glossary's words in the spec. Note what already exists and can be used.

## 2. Choose where it will be tested

List the **seams**: the public boundaries where the behaviour can be observed (an endpoint, a page, a command). Prefer one the repo already tests at, take the highest that works, and keep them few: one is best. Confirm them with whoever asked for the feature, because the tests will be written there and nowhere else.

## 3. Write the spec

Create one ticket in the tracker, with these sections:

```markdown
## Problem Statement

The problem, as the person who has it would tell it.

## Solution

What they will have, from their point of view.

## User Stories

1. As a <who>, I want <what>, so that <why>.

## Implementation Decisions

What was decided: the parts to build or change and their interfaces, data model
changes, API contracts, how it works with other systems.

## Testing Decisions

What a good test is here, the seams chosen in step 2, and similar tests already
in the repo.

## Out of Scope

What this spec does not do, even if someone may expect it.

## Further Notes

Anything else the reader needs.
```

While you write:

- **Make the user stories many.** Go through every kind of user, every screen or command, and what happens on errors, on empty data, without permission. Each story is something a test or a person can check.
- **Leave out file paths and code.** They will be out of date before the work is done. The exception is a small piece that says a decision better than words: a schema, a list of states, the shape of a payload.
- **Leave no question open.** "To be decided" in a spec becomes somebody's guess.
- **No secrets, and nothing private in a public tracker.**

## 4. Check it and publish it

1. Read it again as somebody who knows nothing about the discussion.
2. Label it `ready-for-agent`. It needs no triage.
3. Unless it is so small that one ticket is enough, go on with [/to-tickets by hand](to-tickets.md).

This flow runs no `thecore-workspace` command.

The skill this page follows: [to-spec](https://github.com/mattpocock/skills/blob/main/skills/engineering/to-spec/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
