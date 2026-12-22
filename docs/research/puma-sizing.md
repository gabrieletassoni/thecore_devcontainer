# Sizing Puma from what a stack really gets

Research for GitHub #31, 2026-12-22. The decision it proposes is in [ADR 0011](../adr/0011-puma-is-sized-in-the-container-from-its-own-limits.md) (accepted on 2026-12-22). Nothing in the deploy changes with this note.

## Recommendation

Each installation **states** what its containers may use (compose `mem_limit` and `cpus`), and the backend's entrypoint works out the Puma workers from those limits when the container starts. Without a memory limit it runs one process, as today. An explicit `WEB_CONCURRENCY` always wins.

- A stack added to the host can't change the stacks already there: each one only looks at its own limits.
- Memory decides first, then CPU, then database connections.
- The deploy adds up the limits on the host and warns when they exceed its memory.
- On Labs the answer is one process per stack: the machine has no room for more.

Before any installation runs more than one worker it needs thecore_auth_commons 3.19.0 (failed-login limit shared between workers, thecore_auth_commons#58) and smaller connection pools (see [Connections](#connections)). **The Thecore Installer already runs 5 workers**, so both points already apply to it.

## What runs today

| | This repo's compose (Labs) | Thecore Installer (on-premise) |
| --- | --- | --- |
| `WEB_CONCURRENCY` | not set: one process | `5`, fixed in `environment:`, whatever the machine |
| `RAILS_MAX_THREADS` | `5` | not set: 3, the default in the host's `config/puma.rb` |
| Pool (`DATABASE_POOL`) | 30 per process | 30 per process |
| CPU or memory limits | none | none |
| `max_connections` | 100 (PostgreSQL's default) | 100 |

- The Installer's 5 came with Initech's old installer in 2024, with no reason recorded.
- It sits in the compose file's `environment:`, which beats `env_file`, so an installation's own file can't change it.
- All the host apps checked (myshop, mysensor, mylabel, myapp, myfleet, mystore) have the same `config/puma.rb`: threads only, no `workers`. Puma 8.2 reads `WEB_CONCURRENCY` itself, ignores an empty value, and preloads the app above one worker. The template needs no change.

## What the container can see

Production image `myapp-acme/backend:3.24.3` (Ruby 3.3.14, concurrent-ruby 1.3.8) on a 20-core machine:

| `docker run` | `Etc.nprocessors` | `Concurrent.available_processor_count` | `cpu.max` | `memory.max` | `MemTotal` in `/proc/meminfo` |
| --- | --- | --- | --- | --- | --- |
| no limit | 20 | 20.0 | `max` | `max` | 31.8 GB |
| `--cpus=2 --memory=2g` | **20** | 2.0 | `200000 100000` | 2 GB | 31.8 GB |
| `--cpus=0.5` | **20** | 0.5 | `50000 100000` | `max` | 31.8 GB |
| `--cpuset-cpus=0-1` | 2 | 2.0 | `max` | `max` | 31.8 GB |

- `Etc.nprocessors` ignores a `cpus` limit. concurrent-ruby respects it, so `WEB_CONCURRENCY=auto` does too, but `auto` knows nothing about memory and without a limit takes every core of the host.
- `/proc/meminfo` always shows the host. Only `/sys/fs/cgroup/memory.max` tells what the container may use.

## Memory

### One backend, by number of workers

Throwaway local stack, same image, empty database, 5 threads, after 15 s of load on the sign-in page. MB; PSS shares the pages common to several processes, RSS counts them once per process.

| Shape | Processes | RSS, sum | PSS, sum | Container's anonymous memory |
| --- | --- | --- | --- | --- |
| no `WEB_CONCURRENCY` | 1 | 206 | 175 | **160** |
| `WEB_CONCURRENCY=1` | master + 1 | 368 | 282 | **267** |
| `2` | master + 2 | 541 | 397 | **384** |
| `3` | master + 3 | 713 | 512 | **499** |
| `5` | master + 5 | 1064 | 749 | **737** |

- Each worker adds about **117 MB**, on a base of about 150 MB.
- Copy-on-write helps little: right after boot a worker has 2-4 MB of its own (about 30 the one that answered the first request), after a few seconds of traffic about 115.
- `WEB_CONCURRENCY=1` costs 107 MB more than leaving it unset, for no more capacity in principle. For one worker, leave it unset.
- The boot (migrations, seeds, asset precompile, one after the other in the same container) peaks at 322 MB, page cache included.

### The Solid Queue worker container

Four processes (supervisor, dispatcher, worker, scheduler): 375 MB of anonymous memory in the local stack, PSS 388, RSS 719. It is **bigger than a one-process backend**.

### Labs, read only, no load applied

11 stacks, all restarted by that day's releases, so these are figures of freshly started processes:

| Container | Smallest | Largest | Sum of 11 |
| --- | --- | --- | --- |
| backend (one process) | 193 | 219 | 2.2 GB |
| worker | 323 | 497 | 4.1 GB |
| db | 33 | 74 | 0.5 GB |

The host has 6 cores and 15,992 MB: 9.3 GB used, of which about 2.5 GB by everything else (SQL Server, a pilot private tracker, proxies, frontends), 6.7 GB available.

**What these figures don't show**: a process that has run for weeks on a customer's data, or that builds large PDFs. The formula below therefore budgets 350 MB per worker, three times the measured value. That margin is a choice, not a measurement: check it on Labs after a week without restarts.

## Load

Same local stack: 20 concurrent clients, 10 s after a 5 s warm-up, `GET /users/sign_in`, backend pinned to 6 cores, load generator on other cores.

| Shape | Requests/s | p50 | p95 | p99 | Cores used |
| --- | --- | --- | --- | --- | --- |
| **no `WEB_CONCURRENCY` (baseline)** | 316 | 58 ms | 108 ms | 166 ms | 0.79 |
| `1` | 360 | 51 ms | 86 ms | 116 ms | 0.86 |
| `2` | 581 | 31 ms | 57 ms | 87 ms | 1.80 |
| `3` | 781 | 23 ms | 44 ms | 76 ms | 2.90 |
| `5` | 1065 | 17 ms | 36 ms | 56 ms | 4.30 |

- One Ruby process can't use more than about one core, however many threads it has. Workers are what adds capacity, about one core each: more workers than cores only cost memory.
- One run per shape, on a developer's machine with other containers active (load average about 3 of 20 cores). Trust the trend, not differences of 10-15%, such as the one between the first two rows.
- The page renders HTML and does little database work. A slow query or an external call lets threads help more than here.

### Repeat it

Never against a customer. On Labs only when nobody else is testing.

```bash
# backend started with the entrypoint's command and THECORE_LOGIN_FAILURES_PER_MINUTE=0,
# on an --internal Docker network, --cpuset-cpus 0-5
oha="docker run --rm --network <net> --cpuset-cpus 6-9 ghcr.io/hatoo/oha@sha256:9e8cd7468794d692acda410de42738aa1d2fa0268a5c56d1d58581874ee2b0eb --no-tui"
$oha -z 5s  -c 20 http://<backend>:3000/users/sign_in   # warm-up, discarded
$oha -z 10s -c 20 http://<backend>:3000/users/sign_in   # requests/s, p50, p95, p99
# cores used: difference of usage_usec in /sys/fs/cgroup/cpu.stat, over the elapsed time
# memory: Rss and Pss in /proc/<pid>/smaps_rollup, "anon" in /sys/fs/cgroup/memory.stat
# connections: select client_addr, count(*) from pg_stat_activity
#              where backend_type = 'client backend' group by 1;
```

Repeat for `WEB_CONCURRENCY` unset, 2, 3. An RFID installation also needs the load test of private ticket 6553: the figure that matters there is the time from read to client.

## Sharing a host

| | A stack is added | A stack is removed | Weak point |
| --- | --- | --- | --- |
| **Limits per stack** (recommended) | the others don't change; the deploy warns if the sum no longer fits | nothing breaks; its share stays unused until someone raises another limit and redeploys that stack | someone has to choose the values |
| **Budget file on the host**, read by the deploy | shares change: every stack must be redeployed, or old and new shares overlap | same: redeploy to use the freed share | one more file per host, outside git, that nothing enforces |
| **Counting stacks at deploy time** | wrong at once: the stacks already running keep the share worked out when they were fewer | stacks stay too small until redeployed | the result depends on the order of the deploys |

Only limits are enforced by the kernel. With the other two, a stack that uses more than its share still takes memory from its neighbours.

## Formula

At container start, with `M` = `memory.max` in MB, `C` = CPUs from `cpu.max` (or the cpuset), `T` = `RAILS_MAX_THREADS`:

```
by_memory      = floor((M - 300) / 350)
by_cpu         = floor(C)
by_connections = floor((max_connections - 3 reserved - 10 spare - Solid Queue's 24) / (T + 7))
workers        = max(1, min(by_memory, by_cpu, by_connections))
```

- `WEB_CONCURRENCY` set and not empty: use it, compute nothing. The same goes for `RAILS_MAX_THREADS`.
- `memory.max` is `max`, or can't be read: 1 worker. A memory limit but no CPU limit: also 1, because the cores the container sees belong to the whole host.
- When the result is 1, leave `WEB_CONCURRENCY` unset (saves the master, about 107 MB).
- Print the result and the limit that decided it in the container log.

### Labs: 6 cores, 16 GB, 11 stacks

Safe limits would be about 650 MB (backend), 600 (worker) and 256 (db): 1.5 GB per stack, 16.6 GB for 11, more than the machine has. So Labs stays **without limits and with one process per stack**, which is what the fallback gives. A second worker everywhere would take 3.9 GB of budget out of 6.7 available, for test stacks that are almost idle. For a load test, set `WEB_CONCURRENCY` on that one stack and remove it afterwards.

### A customer server with two apps

Example figures, not a real server: 4 cores, 16 GB, MyApp and MyStore. 4 GB stay for the system, the proxy and the frontends; each app gets 6 GB and 2 CPUs.

| Per app | Limit | Result |
| --- | --- | --- |
| db | 2 GB | |
| worker | 1 GB | |
| backend | 3 GB, `cpus: 2` | by memory 7, by CPU 2, by connections 5: **2 workers** |

With 8 GB instead (3 GB for the system, 2.5 per app: db 768 MB, worker 700, backend 1,090) memory allows 2, so still **2 workers**. Today's Installer starts 5 on both machines.

## Connections

The pool is per **process**, so every worker adds a whole one. A Puma process needs its threads plus 7: 4 Action Cable workers, the Solid Cable listener, its writer and its cleanup. Each of the 4 Solid Queue processes needs at most 5 (3 threads plus 2): 6 leaves one spare.

| Shape | Puma | Solid Queue | Possible total | Against 100 - 3 reserved |
| --- | --- | --- | --- | --- |
| Labs today: 1 process, pool 30 | 30 | 4 × 30 | 150 | over |
| Installer today: 5 workers, pool 30 | 150 | 4 × 30 | 270 | over |
| Proposed: 1 process, 5 threads | 12 | 4 × 6 | 36 | ok |
| Proposed: 2 workers | 24 | 24 | 48 | ok |
| Proposed: 3 workers | 36 | 24 | 60 | ok |
| Proposed: 5 workers | 60 | 24 | 84 | ok |

Those are ceilings. In use, the local stack had 2 connections from the backend with one process, 7 with two workers, 13 with three, 20 with five, plus 5 from Solid Queue. Labs shows 5-7 per stack. So nothing is failing today, but nothing prevents it either. The two containers need two different pool values, while today they share `DATABASE_POOL`.

## State kept in process memory

| State | With several workers |
| --- | --- |
| Failed-login limit (`LoginFailureThrottle`) | **Broken** up to thecore_auth_commons 3.18.0: 5 workers let 100 attempts through instead of 20. Fixed in 3.19.0 (#58), which counts in PostgreSQL |
| `ThecoreSettings` values | Fine: every controller action reloads them (thecore_settings 3.7.1 and later) |
| Action Cable | Fine with Solid Cable, the production adapter of every host checked. Each worker with a subscriber polls the table 10 times a second on its own |
| `Rails.cache` | Fine: no production store is configured, so Rails uses files in `tmp/cache`, shared by the workers of one container |
| `SqlConnection` back-off (myapp-acme) | Weaker: each process waits 5 minutes after a failed SQL Server connection on its own, so an outage leaks a few more file descriptors |
| Registries filled at boot (abilities, endpoints, API attributes) | Fine: same content in every process |
| Threads started at boot, lost in the forked workers | None found in the ATOMs and host apps checked |

Found by searching the code of the ATOMs in myapp-acme and of the host apps for class-level state, memory stores and threads. The ATOMs only other hosts use were not searched.

## Follow-up tickets (not opened)

Once the ADR is accepted, in this order:

1. **thecore_auth_commons / hosts**: 3.19.0 on every host (normal release round), Labs first.
2. **Thecore Installer**, not blocked by the rest: `WEB_CONCURRENCY` no longer fixed in the compose, and pools that fit `max_connections`.
3. **thecore_devcontainer, entrypoint**: work out the workers from the cgroup, with tests on faked cgroup files.
4. **thecore_devcontainer, compose**: optional `mem_limit` and `cpus` for backend, worker and db from the installation's env file; one pool value for the backend and one for the worker.
5. **thecore_devcontainer, `docker-deploy.sh`**: add up the limits on the host and warn when they don't fit.
6. **Thecore Installer**: the same limits and check in its own compose and `bin/check-config`.
7. **thecore_generators**: only the comment in the `config/puma.rb` template.
8. **Labs**: measure the backends and workers again after a week without restarts, and correct the 350 MB.
