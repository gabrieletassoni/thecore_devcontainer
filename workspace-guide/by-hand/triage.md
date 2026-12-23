# /triage by hand

Decide what happens to a request or a bug report, and leave it in a state from which anyone can go on.

**You start from** a ticket someone opened, or a merge request from outside the team, which is a request with code attached. **You end with** exactly one category label and one state label on it, and a comment that explains them.

Triage is the maintainer's decision. If you are not the maintainer, do steps 1 to 3 and propose the outcome in a comment.

## The labels

One **category**:

- `bug`: something is broken;
- `enhancement`: something new or better.

One **state**:

| State | Meaning | Goes to |
| --- | --- | --- |
| `needs-triage` | to be evaluated | any of the others |
| `needs-info` | waiting for whoever reported it | `needs-triage`, when they answer |
| `ready-for-agent` | described completely: an agent, or anyone, can build it | [/implement](implement.md) |
| `ready-for-human` | needs a particular person: a judgement, an access, a manual test | that person |
| `wontfix` | it will not be done | closed |

If a ticket has two states, ask who set them before you go on. The real names in your tracker, if different, are in the Tracker section of your [WORKSPACE.md](../../../WORKSPACE.md).

## 1. See what is waiting

List, oldest first: tickets with no label; tickets in `needs-triage`; tickets in `needs-info` where the reporter has answered since the last comment. On GitHub, for example:

```bash
gh issue list --search "no:label sort:created-asc"
gh issue list --label needs-triage
gh issue list --label needs-info --search "sort:updated-desc"
```

## 2. Read, and look for it

1. Read everything: text, comments, dates, and the code if it is a merge request. If somebody triaged it before, start from their notes and don't ask again what was answered.
2. **Is it already there?** Search the code for the idea, not only for the reporter's words.
3. **Was it already refused?** Look in the repo's `.out-of-scope/` folder and among the closed tickets.

## 3. Check that it is true

- **A bug:** reproduce it, following the reporter's steps, on the version they use. To start from clean data: `thecore-workspace db reset` in the app's folder. This empties its databases, so prepare them again with `bin/rails db:prepare`.
- **A merge request:** check it out, run the tests, see that it does what it says.

Write down what happened: confirmed, and where in the code; not reproduced, and what you tried; or not enough detail. The last one usually means `needs-info`. To find the cause of a hard one, use [/diagnosing-bugs by hand](diagnosing-bugs.md), but not now: triage only needs to know that it is real.

## 4. Fill the gaps

If the request is real but vague, settle the open points with whoever asked, one round of questions at a time, each with the answer you would give. Put a new term in `GLOSSARY.md` and a real decision in an ADR as you go.

## 5. Decide, and write it down

Set the two labels, and leave the comment the outcome needs.

**`ready-for-agent`: a brief.** From now on it is the description of the work, more than the original text. Say what must happen, not how to code it, and leave out file paths and line numbers, which go out of date.

```markdown
## Brief

**Category:** bug / enhancement
**Summary:** one line

**Current behaviour:** what happens now
**Desired behaviour:** what must happen, errors and special cases included

**Key interfaces:** the types, methods or settings involved, by name

**Acceptance criteria:**
- [ ] something that can be checked

**Out of scope:** what not to touch
```

**`ready-for-human`:** the same brief, plus why it needs a person and which one.

**`needs-info`:** what is clear, and questions that can be answered. "Which version, and what did the screen say?", not "please give more details".

```markdown
## Triage notes

**What we know so far:**
- ...

**What we still need from you:**
- ...
```

**`wontfix`,** then close the ticket:

- *it already exists:* say where;
- *a bug you will not fix:* say why, politely;
- *an enhancement you refuse:* write the reason in the repo, in `.out-of-scope/<concept>.md`: what it is, why not, and the tickets that asked for it. One file per idea, so add to the existing one if there is one. Link it in the comment. The next person who asks finds the answer.

**A security problem** never waits in the queue: see [CRA and security by design](../rules/cra-and-security-by-design.md). In a public tracker, don't publish how to exploit it.

## 6. Come back to it

Look at `needs-info` regularly. When the reporter answers, put the ticket back in `needs-triage` and start again from your notes.

The skill this page follows: [triage](https://github.com/mattpocock/skills/blob/main/skills/engineering/triage/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
