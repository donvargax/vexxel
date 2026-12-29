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
  other requests out for a `std.sync.Mutex`, `Shared.with_mutex` or `std.sync.Semaphore` permit it
  holds. Not covered: a `SingleFlight` leader, where a second request for the same key blocks the
  thread the leader needs, so neither is answered and the server ignores SIGTERM (seen in a test);
  a SQL transaction (the lane's next request could join an open SQLite transaction) and a
  hand-written `BEGIN`.

## The server

- **A default for `--max-tries`.** Waiting `try` requests have no limit unless the operator gives
  one. A default may return after measuring what a waiting try costs and how many wait in practice.
- **A hostname for each app.** Serve an app at the root of `NAME.<domain>`, alongside `/APP/`, so
  root-relative links and browser calls work unchanged.
