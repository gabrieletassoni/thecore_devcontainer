# /code-review by hand

Read a change twice, with two different questions: does it follow our **standards**, and does it do what the **spec** asked? Code can be right on one and wrong on the other, so the two readings, and their results, stay separate.

**You start from** a branch, yours or someone else's, before it is merged. **You end with** two short lists of findings, and the important ones fixed.

When you review your own work, take a break first, and read the difference as if someone else had written it.

## 1. Fix what you compare with

For a ticket or a spec it is the release line. Use its name on the forge, not your local copy, which may be old:

```bash
git fetch origin
git log origin/release/N..HEAD --oneline          # the commits
git diff --merge-base origin/release/N            # the changes
git ls-files --others --exclude-standard          # new files not committed yet
```

If the difference is empty, or shows things you did not touch, you have the wrong starting point: stop and correct it.

## 2. Get the two references

- **The spec:** the ticket the commits refer to, and the spec above it.
- **The standards:** the [rules](../README.md#rules), the repo's `CLAUDE.md`, its `CODING_STANDARDS.md` or `CONTRIBUTING.md` if it has them, and its ADRs.

Skip whatever a tool already checks (rubocop, Brakeman, the pipeline).

## 3. First reading: standards

Go through the whole difference, file by file. Write down:

1. **Every place that breaks a written standard,** with the standard. These are to be fixed.
2. **Every bad smell,** as a suggestion: it is a judgement, and a written standard of the repo wins over it. The ones to look for:

| Smell | What you see | What to do |
| --- | --- | --- |
| Mysterious name | a name that doesn't say what it is | rename it |
| Duplicated code | the same logic in two places of the change | extract it once |
| Feature envy | a method that uses another object's data more than its own | move it there |
| Data clumps | the same few values always passed together | make them one object |
| Primitive obsession | a string or number standing for a concept | give it a type |
| Repeated switches | the same `case` in several places | one map, or polymorphism |
| Shotgun surgery | one change that touches many files a little | gather it in one place |
| Divergent change | one file changed for unrelated reasons | split it |
| Speculative generality | options and hooks nobody asked for | delete them |
| Message chains | `a.b.c.d` | hide the walk behind one method |
| Middle man | a class that only passes calls on | call the real one |
| Refused bequest | a subclass that ignores most of its parent | use composition |

## 4. Second reading: spec

Put the ticket next to the difference, and start from the ticket this time. Write down, quoting the ticket's words:

1. **Missing or partial:** go through the acceptance criteria one by one, and find the code and the test for each.
2. **Not asked for:** anything in the difference that no line of the ticket explains.
3. **Done, but wrong:** try the case in your head or in the running app, errors and empty data included.

If there is no ticket or spec, say so and do only the first reading.

## 5. Write the result

Keep the two lists apart, and don't merge them into one ranking: the worst of one must not hide the other.

```markdown
## Standards

- <file>: <what>, against <standard>. To fix.
- <file>: possible duplicated code with <file>. Suggestion.

## Spec

- "<words of the ticket>": missing for <case>.

2 on standards (worst: <...>), 1 on spec (worst: <...>).
```

Post it as a comment on the merge request.

## 6. Fix and close

Fix broken standards and every spec finding; decide on the suggestions, and leave a line for those you don't take. This is also the moment for the refactoring you put off during [/tdd](tdd.md), with the tests green. Then run the suite again (`thecore-workspace test <gem>` for an ATOM), push, and answer the comment. After large fixes, read the new difference once more.

The change can be merged when no important finding is left and the pipeline is green: [From a ticket to release/N](../releasing/ticket-to-merge.md#7-wait-for-a-green-pipeline).

The skill this page follows: [code-review](https://github.com/mattpocock/skills/blob/main/skills/engineering/code-review/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
