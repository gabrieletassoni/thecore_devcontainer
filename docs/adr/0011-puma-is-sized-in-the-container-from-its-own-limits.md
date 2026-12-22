# Puma is sized when the container starts, from the container's own limits

**Status**: proposed (2026-12-22, GitHub #31)

Every stack deployed by this repo runs one Puma process, whatever the machine, and one Ruby process can't use more than about one core. The Thecore Installer does the opposite: a fixed `WEB_CONCURRENCY: 5`, also whatever the machine. Several stacks often share a Docker host, and there memory runs out before anything else. Measurements and worked examples: [docs/research/puma-sizing.md](../research/puma-sizing.md).

**Decision**: an installation states what its containers may use, and the backend sizes itself from that.

- **Limits**: the compose accepts an optional `mem_limit` and `cpus` for `backend`, `worker` and `db`, taken from the installation's env file.
- **Who computes**: the backend's entrypoint, at every start, reading `memory.max` and `cpu.max` of its own cgroup. Workers = the smallest of (memory - 300 MB) / 350 MB, the CPUs, and what `max_connections` allows, but never less than 1. The log says which one decided.
- **Fallback**: without both a memory and a CPU limit, one process. For the stacks this repo deploys that is today's behaviour, so an installation that sets nothing sees no change.
- **One worker means no cluster**: `WEB_CONCURRENCY` stays unset, which saves the master process.
- **Override**: `WEB_CONCURRENCY` and `RAILS_MAX_THREADS` in the installation's env file always win. No compose file may fix them in `environment:`, which would beat the env file.
- **Threads** stay at 5.
- **Pools** follow the threads: threads + 7 for each Puma process, 6 for each Solid Queue process, set separately for the two containers instead of 30 for all.
- **Shared hosts**: the deploy adds up the memory limits of the containers on the host and warns when they, plus a reserve for the system, exceed its memory. It never changes another stack.
- **Precondition**: more than one worker only with thecore_auth_commons 3.19.0 or later (failed-login limit shared by the workers, thecore_auth_commons#58).

The Thecore Installer adopts the same rules in its own compose. There an installation that sets no limits goes from 5 workers to 1, so its limits must be chosen in the same release.

## Considered options

- **`WEB_CONCURRENCY=auto`**: already in Puma, but it looks at CPUs only. Without a limit it starts one worker per core of the host, for every stack on it.
- **A budget file on the host**: nothing enforces it, and every change means redeploying all the stacks.
- **Counting the stacks at deploy time**: wrong as soon as another stack is added, because the running ones keep the share they were given.
- **The deploy computes the workers**: the value would go stale when the limits change, and the Installer would need its own copy of the calculation.
- **A fixed number of workers for everybody**: too many for a small server, too few for a large one.

## Consequences

- Adding or removing a stack never requires touching the others. Giving a removed stack's share to another one means raising that one's limits and redeploying it.
- Someone chooses the limits for each installation. The research note has two worked examples to start from.
- A container that goes over its memory limit has a process killed, instead of the whole host running out. A limit set too low therefore hurts: the 350 MB per worker is three times what was measured on short runs, and has to be checked on processes that have run for a week.
- Labs keeps one process per stack: limits that are safe for its 11 stacks add up to more than its 16 GB.
- Rollout is on Labs first, after this ADR is accepted.
