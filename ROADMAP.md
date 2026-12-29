# Roadmap (draft)

Later improvements to native Blood apps. Nothing here is built or scheduled. What is built, and its
limits, are in the [README](README.md#native-apps).

- **Kubernetes-style limits, first.** A CPU request as a floor and a scheduling weight, no CPU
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
  other requests out only for a `std.sync.Mutex` or `Shared.with_mutex` it holds. Not tracked: a
  semaphore permit, a `SingleFlight` leader, a SQL transaction (the lane's next request could
  join an open SQLite transaction) and a hand-written `BEGIN`. **A semaphore permit held across
  a wait can hang the app for good:** a second request that wants the permit blocks the serving
  thread the first needs to go on. Seen in a test: neither request answered, later ones to that app
  timed out, and the server did not stop on SIGTERM. A `SingleFlight` follower would likely do the
  same (not tested).
- **Several serving loops.** An app has one; one that forks several is refused at deploy.
- **Liveness and readiness checks.** The server learns that an app is broken only when a
  request crashes it.
- **Hardware memory domains.** Keep one app's memory out of reach of another's, using what the
  processor offers. Today a fault can damage what
  the whole process shares.
- **Time-slicing compute.** Let a long computation yield, so it shares a thread instead of holding
  it until it ends.
- **Memory leaked by failed calls.** A trapped call or a crashed copy does not free what it held.
- **Unloading.** Free an old version's code and memory after a deploy or a rollback. A loaded
  library cannot yet be assumed safe to close.
- **Code the operator does not trust.** Split each app into its own code and a wrapper that alone
  holds capabilities, so an app's declared effects limit what it can reach. Today they only record
  what it says it needs.
- **Third-party Git dependencies.** A native app may only use the packages Vexxel ships. Fetching
  others at build time needs a threat model first.

## The server

- **A default for `--max-tries`.** Waiting `try` requests have no limit unless the operator gives
  one. A default may return after measuring what a waiting try costs and how many wait in practice.
- **A hostname for each app.** Serve an app at the root of `NAME.<domain>`, alongside `/APP/`, so
  root-relative links and browser calls work unchanged.
