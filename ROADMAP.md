# Roadmap (draft)

What may come later, for native Blood apps and the server. Nothing here is built or has a date. What
is built, and its limits, are in the [README](README.md#what-works-today).

- **First after release: sweep the waits for another request's signal** (channels, latches, barriers, flags with no time limit, `wait_any`, `pkg.cache`'s loading), which can hang a worker route.
- **CPU and memory requests per app, next.** Kubernetes-style: a CPU request as a floor and a
  scheduling weight, no CPU ceiling, and a memory request equal to its limit. How to do this inside
  one server is open. Known so far:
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
- **Several serving loops.** Let apps that start several serving loops deploy unchanged. Three
  document viewers are the only reported examples so far. In the first version, Blood rejects a
  serving call inside a `fork` with `worker_violation`, and Vexxel explains the error at deploy
  time.
- **More programs as they are.** On a [worker route](README.md#requests-that-wait), a closure or
  other function passed as an argument can pause when the compiler can trace the call. We still need
  to handle waits in functions stored, returned or passed to another thread or pool, and in calls
  shared with ordinary routes. Those waits can hold a serving thread. A deploy also refuses `ffi`
  and more than one program. Apps that listen themselves in other ways than the README lists, read
  arguments or start their own program file are not served.
- **Every wait pauses (async).** Let a call that waits give up its thread wherever it is made
  from. Worker routes do for socket waits, `std.tasks.sleep` and file flushes; ordinary routes and
  everything else still hold theirs.
- **Overlap on ordinary routes.** Needs a build-time check that the handler's layer holds nothing
  two requests may not share.
- **Other things held across a wait.** A request that waits on a worker route keeps its app's
  other requests out for a `std.sync.Mutex`, `Shared.with_mutex`, `std.sync.Semaphore` permit or
  `std.sync.SingleFlight` run it holds. Not covered: a SQL transaction (the lane's next request
  could join an open SQLite transaction) and a hand-written `BEGIN`.
- **The compiler makes the state machines itself**, so the separate C++ pass
  (`native/compiler/blood_suspend.cpp`) goes away.

## The server

- **A native server on macOS and Windows.** The server does not link on either: `pkg/apps` calls C
  functions they do not have. Nobody is porting it. With Blood 0.0.25 the linker reported these
  missing:
  - macOS arm64: `__errno_location`, `ppoll`, `pthread_getattr_np`.
  - Windows x86-64: `__errno_location`, `clock_gettime`, `dlopen`, `dlsym`, `fdatasync`, `fsync`,
    `getcontext`, `makecontext`, `mmap`, `mprotect`, `munmap`, `ppoll`, `pthread_attr_destroy`,
    `pthread_attr_getstacksize`, `pthread_getattr_np`, `pthread_key_create`, `pthread_self`,
    `pthread_setspecific`, `sigaction`, `swapcontext`.

  A linker lists what it could not find, so a port may meet more after these.
- **Multi-tenancy**, with a micro VM.
- **Is one server the right design?** Measure the same apps as plain Blood processes and as pods,
  and publish the numbers.
- **Sign-in beyond one shared key.**
- **More from performance in CI.** CI [reports](README.md#speed-and-memory) speed and memory on
  every change and fails nothing. Still open: whether any figure
  should be judged. A few repeated samples do not establish a general noise floor to judge it by.
- **A default for `--max-tries`.** Waiting `try` requests have no limit unless the operator gives
  one. A default may return after measuring what a waiting try costs and how many wait in practice.
- **Certificates from Let's Encrypt.** Apps have hostnames over HTTPS
  ([README](README.md#apps-at-their-own-hostnames)), signed by an authority of the server's own that
  each browser has to be told to trust. For a public domain, get certificates every browser accepts
  already, and renew them.
- **Renewal of the server's own certificates.** They last a year by default. After that the operator
  makes new ones by hand.
- **Plain HTTP that leads to HTTPS.** `/APP/` stays on plain HTTP and does not redirect to the app's
  hostname. Whether it should, and when, is open.
- **Restart an app that never gives its thread back.** The [checks](README.md#checks) can only report
  one as busy: nothing interrupts native code that loops or blocks its thread.
- **Checks: measure the defaults.** The intervals, timeouts and counts are Kubernetes' or this
  project's guesses, tried on small apps only. Measure how long real apps take to start and to answer
  a check, then keep or change them.
- **Two copies during a deploy.** An app with a readiness check answers 503 from a deploy until the
  new version passes. Keeping the old copy until then needs both to run at once.

## Next

- **Progressive delivery.** Send a share of an app's traffic to a new version, then promote it or
  roll it back on what the telemetry shows.
- **Synthetic tests, the check for that rollout.** An app ships its scenarios
  ([blood-bdd](https://github.com/donvargax/blood-bdd) built in, other kinds of test possible). The
  server runs them after each deploy and on a schedule, and they decide the rollout.

## Later

- **Source view.** Show an app's code on the dashboard, with revisions and syntax highlighting,
  after the first release.
- **Dashboard as an app.** Host the dashboard on Vexxel like any other app.
- **Resources declared by an app.** An app says in code what it needs from a provider, such as a
  database or a bucket, and the server creates it, the way Alchemy does for TypeScript.
- **Settings and secrets.** Give each app its own, in place of the server's environment, which every
  native app can read.
- **Backups.** Back up and restore an app's data.
- **Scheduled work.** Cron and background jobs.
- **An MCP server.** Agents without a shell could deploy, list and roll back apps, read logs and
  traces, and use live import, try and publish through MCP tools.

## Experiments

- **Devour as an app.** Have the server host Devour, the telemetry store, as an app.
- **Browser ingestion.** Send errors and events from an app's pages to the collector, in the manner
  of Sentry and PostHog.

## Its own project

- **A load tester.** Vexxel could use a separate tool written in Blood to run scripted load tests.
