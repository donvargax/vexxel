# Per-app CPU and memory limits

A design still being worked out: the policy below is decided, its shape can change a lot, and it is
**not built**. A native app has no CPU or memory limit today. A Wasm app has [its own limits](../../README.md#limits-of-each-app), and a native app that crashes is
[started again](../decisions/crash-containment.md), which is not a memory limit.

## Problem

Apps [share one process](../decisions/native-apps.md). One app can use up the memory, and take the
server with it, or keep a thread from its neighbours.

## Decision

Limits follow Kubernetes' model:

- A CPU request is a floor and a scheduling weight.
- A memory request equals the memory limit.
- An app that exceeds its memory limit has that request fail, and is loaded again fresh.
- There is no CPU limit unless one is set, and a CPU limit only pauses work. It never ends a call.
- Ending a call is a separate timeout, off by default, which also loads the app again fresh.

How to do this inside one server is open.

## Known so far

- A watchdog raising the compiler's loop-check flag would measure elapsed time, waits included,
  can end a call but not pause it, and misses some runtime paths and C code such as SQLite.
- Stopping a call can leave a lock held. In a test rig with one worker, two calls to the app and
  four to its neighbour were still unanswered after 60 s. Not stopping it during initialization
  does not free waiters already there.
- Counting memory per app means intercepting allocations for the app's lifetime, including
  resizing, mappings and `aligned_alloc`, which the rig's hooks missed.

Once we can measure CPU and memory use per app, chart both over time on each app's dashboard.

## Not chosen

- **A container for each app with the platform's limits**, the simplest way there is: Dokku
  [sets CPU and memory limits per app](https://dokku.com/docs/advanced-usage/resource-management/),
  and apps are unlimited until you do. Vexxel is first trying to get the same inside
  [one server](../decisions/native-apps.md). The two are **not measured** against each other.
- **Refuse the allocation over the limit and let the app carry on.** An app near its limit would
  keep answering small requests and failing large ones, with nothing to reset it, and an update
  refused halfway would stay half made in memory.
- **A CPU limit that ends the call.** Work stopped midway can leave state half made or a lock held.

## Tradeoff

- A reload loses what the app kept in memory.
- A reload has to give the old copy's memory back, which a crash [does not do
  today](../decisions/crash-containment.md).
- Counting one app's memory in a shared process means [intercepting its
  allocations](#known-so-far) for as long as it lives.

## Held by

Nothing: none of this is built.
