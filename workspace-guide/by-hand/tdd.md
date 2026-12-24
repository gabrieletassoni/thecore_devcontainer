# /tdd by hand

Build a change one small test at a time: a test that fails, the least code that makes it pass, then the next one.

**You start from** a ticket and its branch ([/implement by hand](implement.md)). **You end with** commits holding the change and its tests together, all green.

## 1. Agree where to test

A **seam** is a public boundary where you can see what the code does without looking inside it: an HTTP endpoint, a page, a model's public method, a job, a command.

1. Take the seams from the ticket or its spec ("Testing Decisions"). If they are there, they are already agreed.
2. If they are not, write down the seams you propose, each with one line on what a test there catches and what it misses. Prefer a seam the repo already tests at, and the highest one that shows the behaviour. Confirm the list with whoever owns the ticket, in a comment on it.
3. Write no test anywhere else.

## 2. Get ready

From the app's or ATOM's folder, or the ticket's worktree:

```bash
thecore-workspace db create    # only in a new worktree or checkout: it makes the _dev and _test databases
bin/rails test                 # in an ATOM: bundle exec rake test
```

Start from a green suite. If it is already red, fix that first, or your own red will mean nothing.

If the change is in an ATOM and your apps use it, link it, so that you can try it in them as you go:

```bash
thecore-workspace link <gem> [--app <app>]
```

## 3. The loop

Repeat until every acceptance criterion of the ticket has its test:

1. **Pick one behaviour,** the smallest that is still useful to someone. On the first round take the thinnest path that goes all the way through.
2. **Write one test for it,** at a seam. Name it after the behaviour ("an order without lines is refused"), not after the code.
3. **Run it and see it fail,** for the reason you expect: `bin/rails test test/models/order_test.rb:42`. A test that passes at once, or fails for a typo, proves nothing yet: fix the test.
4. **Write the least code that makes it pass.** Nothing for a test you have not written.
5. **Run the test, then its file.** Green: commit, or go straight to the next behaviour. Red: fix the code, not the test, unless the test was wrong.

Don't write all the tests first and then all the code: you would test what you imagine, not what you learned in the last round. Don't tidy the design during the loop either: note it down, and do it at the review, with every test green ([/code-review by hand](code-review.md)).

## 4. Check each test

A test is worth keeping when you can answer yes to all of these:

- Would it still pass if I rewrote the inside and kept the behaviour? If not, it tests the implementation: a private method, a call to a mocked internal object, a query on the database where the interface could tell you the same.
- Does the expected value come from somewhere other than the code? Write the number or text you worked out by hand or read in the spec, never the same formula again.
- Do I mock only what is outside the system (another service, the clock, the mail server)? And does the mock answer what the real one answers, taken from its documentation or a recorded response?
- Does it check one thing?

## 5. Finish

1. Run the whole suite and rubocop.
2. If the change is in a linked ATOM, run its suite and those of the linked apps: `thecore-workspace test <gem>`. Do it before any version bump. When you are done, `thecore-workspace unlink <gem>`.
3. If the tests raised the coverage, raise `.coverage-floor.yml` too. It never goes down.

```ruby
# Good: the behaviour, through the public interface, with a value worked out by hand.
test "an order's total includes VAT" do
  order = Order.create!(lines: [Line.new(price: 100, quantity: 2)], vat_rate: 22)
  assert_equal 244, order.total
end

# Bad: repeats the code's own formula, so it can never disagree with it.
test "total" do
  assert_equal order.lines.sum { |l| l.price * l.quantity } * (1 + (order.vat_rate / 100.0)), order.total
end
```

The skill this page follows: [tdd](https://github.com/mattpocock/skills/blob/main/skills/engineering/tdd/SKILL.md) (public, by Matt Pocock).

Back to [By hand](README.md).
