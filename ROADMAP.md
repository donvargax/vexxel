# Roadmap (draft)

Later improvements to native Blood apps. Nothing here is built or scheduled. What is built, and its
limits, are in the [README](README.md#native-apps).

- **First after release: sweep the waits for another request's signal** (channels, latches, barriers, flags with no time limit, `wait_any`, `pkg.cache`'s loading), which can hang a worker route.
- **Kubernetes-style limits, next.** A CPU request as a floor and a scheduling weight, no CPU
  ceiling, and a memory request equal to its limit. How to do this inside one server is open. Known
  so far:
  - A watchdog raising the compiler's loop-check flag would measure elapsed time, waits included,
    can end a call but not pause it, and misses some runtime paths and C code such as SQLite.
  - Stopping a call can leave a lock held. In a test rig with one worker, two calls to the app and
    four to its neighbour were still unanswered after 60 s. Not stopping it during initialization
    does not free waiters already there.
  - Counting memory per app means intercepting allocations for the app's lifetime, including
    resizing, mappings and `aligned_alloc`, which the rig's hooks missed.

  Once we can measure CPU and memory use per app, chart both over time on each app’s dashboard.
- **After release: take the worker handler where the pool runs.** A helper that provides only
  `http.WorkerLane.FromPool` has to hold `http.WorkerHandler`, which Blood does not ask of it.
  `WorkerPool.run` already does. Whether the server can take the handler there is not proven.
- **More programs as they are.** Today a function that can wait used as a value holds a serving
  thread while it waits (seen in real apps that bind their own server), and a deploy refuses `ffi`
  and more than one program. Apps that listen themselves in other ways than the README lists, read
  arguments or start their own program file are not served.
- **Async.** Let a call that waits give up its thread wherever it is made from. Worker routes
  do for socket waits, `std.tasks.sleep` and file flushes; ordinary routes and everything else
  still hold theirs.
- **Overlap on ordinary routes.** Needs a build-time check that the handler's layer holds nothing
  two requests may not share.
- **Other things held across a wait.** A request that waits on a worker route keeps its app's
  other requests out for a `std.sync.Mutex`, `Shared.with_mutex`, `std.sync.Semaphore` permit or
  `std.sync.SingleFlight` run it holds. Not covered: a SQL transaction (the lane's next request
  could join an open SQLite transaction) and a hand-written `BEGIN`.

## The server

- **Performance in CI.** CI will measure performance and resource use on every change and show
  regressions before merge.
- **A default for `--max-tries`.** Waiting `try` requests have no limit unless the operator gives
  one. A default may return after measuring what a waiting try costs and how many wait in practice.
- **A hostname for each app.** Serve an app at the root of `NAME.<domain>`, alongside `/APP/`, so
  root-relative links and browser calls work unchanged.
- **Liveness and readiness checks for apps.** A liveness check would tell the server that an app's
  running copy is stuck and needs replacing; a readiness check, that it cannot take requests yet.
  Today a crash is noticed without either: a copy that segfaults is retired and started again after
  growing delays. A call that never ends is not noticed. Open: what an app would provide to be
  checked, how a check gets an answer while the app is busy, what the server does with an app that
  is not ready, and how to replace a stuck copy when stopping its call can leave a lock held.
