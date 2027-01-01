# Batched releases

Test and release cycles are long, so releases are moved as far right as possible.

- **Merge often, release rarely.** Tickets merge into `release/N` as soon as they are done and green. Merging publishes nothing, except a version bump in an ATOM, or in a host app that has not moved to release candidates yet ([Branching and tags](branching-and-tags.md)).
- **One release batches as many tickets as it can.** A release is cut when the batch is worth a test cycle, not after every ticket.
- **Exceptions:** a security fix is released as soon as it is fixed ([CRA and security by design](cra-and-security-by-design.md)), and so is a fix a customer is blocked on.
- **Sweeps are batched too.** A change every host app or ATOM must adopt (a new Rails, a new CI job, a new convention) is made as one sweep across the Workspace, one merge request per repo, released with each repo's next batch.
