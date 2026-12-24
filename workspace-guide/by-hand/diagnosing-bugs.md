# /diagnosing-bugs by hand

Find the real cause of a hard bug or of a slowdown, and fix it so that it cannot come back unseen.

**You start from** a report of something broken, wrong or slow. **You end with** a fix, a regression test, and the cause written in the commit.

Do the steps in order. The usual mistake is to read the code and guess before step 1 is done.

**Hide the secrets.** Logs, requests and dumps hold passwords, tokens and personal data. Put `<REDACTED>` in their place before you paste anything into a ticket ([Secrets](../rules/secrets.md)).

## 1. Get one command that fails because of the bug

This is most of the work. You need a command that you can run again and again, that is red while the bug is there and will be green when it is gone. Try these ways, roughly in this order:

1. a failing test, at whatever level reaches the bug;
2. a `curl` script against the running app;
3. a command run on a known input, its output compared with the right one;
4. a browser script that clicks and checks the page;
5. a real request or file, saved and played back;
6. a small throwaway script (`bin/rails runner tmp/repro.rb`) that calls only the broken part;
7. many random inputs, when it is wrong only sometimes;
8. `git bisect run <command>`, when it worked in an older version;
9. the same input through two versions or two settings, comparing the results;
10. a person clicking through a written list, as the last resort.

In a Workspace:

- use a separate worktree with its own databases, so that you can break things: `thecore-workspace db create`, and `thecore-workspace db reset` to start clean;
- check first what you are really running: `thecore-workspace status` shows the linked ATOMs, and a bug may be in local code that nobody else has;
- to see whether the bug is in an ATOM, or to change one while you look, `thecore-workspace link <gem> --app <app>`;
- to compare with an older ATOM, use an older `Gemfile.lock` in the worktree.

Then make the command better. It must take seconds, not minutes; check the exact symptom that was reported, not only "no error"; and give the same answer every time, so fix the clock, the random seed, the network. If the bug comes only sometimes, make it come more often: a hundred runs, in parallel, under load. One time in two is enough to work with, one in a hundred isn't.

**Go on only when** you have run the command, seen it red, and it is red for the reported symptom.

If you can't build it, stop. Write on the ticket what you tried, and ask for what is missing: access to where it happens, a log or a recording without secrets, or leave to add temporary logging there. Don't guess instead.

## 2. Make it small

1. Check that it is the reported bug and not another one near it. Write down the exact error, wrong value or time.
2. Remove one thing at a time: data, settings, steps, callers. Run the command after each cut, and put back only what makes the bug disappear.

It is small enough when removing anything else turns it green. What is left points at the cause.

## 3. Write down three to five possible causes

Put the most likely first. For each, write what you will see if it is true: "if the cache is the cause, the bug disappears when I turn it off". A cause that predicts nothing can't be tested, so make it sharper or drop it.

Show the list to someone who knows the system. A single "we changed that last week" can save a day.

## 4. Test them, one at a time

Change one thing at a time, and always to check one prediction.

1. First a debugger or a console: put `debugger` in the code and look. One stop is worth ten log lines.
2. Then a few log lines, placed where two causes would give different values. Start each with the same mark, for example `[DEBUG-a4f2]`, so that you can find them all later.
3. **For something slow,** measure before you touch it: the time, the number of queries, `EXPLAIN ANALYZE`. Then halve the problem until you find the slow part.

Cross out what turns out false, and go back to step 3 if nothing is left.

## 5. Test, then fix

1. Turn the small case into a test, at a seam where the bug really happens ([/tdd by hand](tdd.md)). If you can only test it in a way that would not have caught it, don't write a false test: write on the ticket that the code has no good place to test this, because that is a finding too.
2. See the test fail.
3. Fix the cause, not the symptom.
4. See it pass.
5. Run the command of step 1 again, on the original case and not only on the small one.

## 6. Clean up

- [ ] the original case works;
- [ ] the regression test is in, or the ticket says why there is none;
- [ ] no temporary log is left: `grep -rn "DEBUG-a4f2" .` finds nothing;
- [ ] throwaway scripts are deleted;
- [ ] linked ATOMs are unlinked: `thecore-workspace unlink <gem>`;
- [ ] the commit message says what the cause was.

The fix then goes like any other change: a `fix:` commit on a `feature/<ticket>` branch, [/code-review](code-review.md), and a merge request ([From a ticket to release/N](../releasing/ticket-to-merge.md)). For a security problem, read [Previous majors](../releasing/previous-majors.md) too.

The skill this page follows: [diagnosing-bugs](https://github.com/mattpocock/skills/blob/main/skills/engineering/diagnosing-bugs/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
