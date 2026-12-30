# A crash ends the app's copy, not the server

## Problem

Native apps [share the server's process](native-apps.md), where a segfault normally ends everything.

## Decision

The server catches a segfault in an app's code, ends that call and retires the copy that faulted: it
is never entered again. After a wait that grows with repeated crashes, the next request starts a
fresh copy of the same version, loaded so that it shares nothing with the old one. A call that traps,
as on an index out of bounds, also answers 503, and the next request starts the app again without
that wait. [Native apps](../../README.md#native-apps) says what a caller sees.

## Not chosen

- **Let the process die and be started again**, the simplest choice: a platform does that for a
  crashed container, as under Dokku's [restart
  policies](https://dokku.com/docs/processes/process-management/#restart-policies). Here it would
  interrupt every app for one app's fault. **Not measured.**
- **A process for each app**, so that the operating system contains the fault. See
  [native apps](native-apps.md). **Not measured.**
- **Keep serving from the copy that faulted.** The fault may have left its memory half written.

## Tradeoff

- This contains accidents, not a hostile app.
- What the crashed copy held, its memory and open files, stays until the server restarts, and a
  lock it held stays held.
- A fault outside the app's code, or on a thread the app started itself, still ends the server.
- The app's other requests that were waiting fail too.

## Held by

The [native app scenarios](../../pkg/vexxeld/features/native.feature) `ID-NATIVE-02` and `03`, and
`ID-CHECK-12` among the [check scenarios](../../pkg/vexxeld/features/checks.feature).
