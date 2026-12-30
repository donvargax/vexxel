# One thread per native app, and only worker routes overlap

## Problem

While one request of an app waits, the next should be answered. An app was not necessarily written
for two of its requests to run at once, and what it keeps in memory should stay in one place.

## Decision

A running native app is one copy that belongs to one of the server's serving threads. Its requests
run there one at a time, with one exception: a handler on a worker route is set aside where it
waits, and the thread takes other requests meanwhile. A worker route is where a Blood app already
says that a handler may run beside others. [Requests that wait](../../README.md#requests-that-wait)
says which waits pause and which hold the thread.

## Not chosen

- **Overlap on every route**, as Go's `net/http` does by [giving each connection its own
  goroutine](https://github.com/golang/go/blob/go1.25.0/src/net/http/server.go#L3423) and leaving
  shared state to the app. An ordinary Blood handler may hold state that two requests may not share,
  and Vexxel has [no check for that](../../ROADMAP.md). **Not measured.**
- **A thread for each waiting request**, on the app's own worker pool. A waiting request then keeps
  its thread from all other work. **Not measured** on Vexxel; see [the compiler](compiler.md).
- **A copy of the app on each thread.** A stateless app keeps no state in memory between requests.
  Its copies could serve as interchangeable replicas, as in Kubernetes. For a stateful app, each
  copy would have its own state. Vexxel has no check to tell which apps are stateless.

## Tradeoff

- An app's request handlers never run on two of the server's threads at once, so one busy app
  cannot use a second CPU for them.
- A wait that does not pause holds the thread, and with it the requests of other apps on it.
- An app that waits on an ordinary route gets no overlap until the route is made a worker route.

## Held by

The [native app scenarios](../../pkg/vexxeld/features/native.feature) `ID-NATIVE-09`, `10`, `13` to `16` and `18`.
