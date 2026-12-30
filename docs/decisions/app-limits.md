# Per-app CPU and memory limits

The policy below is decided and **not built**. A native app has no CPU or memory limit today. A Wasm
app has [its own limits](../../README.md#limits-of-each-app), and a native app that crashes is
[started again](crash-containment.md), which is not a memory limit.

## Problem

Apps [share one process](native-apps.md). One app can use up the memory, and take the server with
it, or keep a thread from its neighbours.

## Decision

Limits follow Kubernetes' model:

- A CPU request is a floor and a scheduling weight.
- A memory request equals the memory limit.
- An app that exceeds its memory limit has that request fail, and is loaded again fresh.
- There is no CPU limit unless one is set, and a CPU limit only pauses work. It never ends a call.
- Ending a call is a separate timeout, off by default, which also loads the app again fresh.

How to do this inside one server is open ([roadmap](../../ROADMAP.md)).

## Not chosen

- **A container for each app with the platform's limits**, the simplest way there is: Dokku
  [sets CPU and memory limits per app](https://dokku.com/docs/advanced-usage/resource-management/),
  and apps are unlimited until you do. Vexxel is first trying to get the same inside
  [one server](native-apps.md). The two are **not measured** against each other.
- **Refuse the allocation over the limit and let the app carry on.** An app near its limit would
  keep answering small requests and failing large ones, with nothing to reset it, and an update
  refused halfway would stay half made in memory.
- **A CPU limit that ends the call.** Work stopped midway can leave state half made or a lock held.
  A watchdog on the compiler's loop checks would end a call, not pause it.

## Tradeoff

- A reload loses what the app kept in memory.
- A reload has to give the old copy's memory back, which a crash [does not do
  today](crash-containment.md).
- Counting one app's memory in a shared process means intercepting its allocations for as long as
  it lives.

## Held by

Nothing: none of this is built.
