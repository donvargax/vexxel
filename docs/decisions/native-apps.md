# Native apps run as child processes of the server

## Problem

Publishing should mean sending an app's source to a server that is already running, with many apps
sharing it ([why](../../README.md#why)). Those apps are ordinary Blood web programs, which use
packages, a database and the network. A Wasm guest on Vexxel
[can use none of them](../../README.md#what-a-hosted-app-can-do).

## Decision

The server builds a native app from its source into an ordinary program and runs it as a process of
its own. `pkg/http` listens on a free loopback port whatever address the app names; the server keeps
the public address and passes each request's bytes to the process and back. Every other request goes
to the server's own door. [Native apps](../../README.md#native-apps) lists what works.

## Not chosen

- **Inside the server's process**, as a library, which the image did before and `--native` still
  does. It shares threads across apps and has checks and crash containment there, but it needs a
  compiler that makes state machines, a patched `http.serve`, and it serves only some ways of serving
  ([what it does](../../README.md#apps-inside-the-servers-process)).
- **A container for each app,** under a platform that starts and limits it. It is the simplest way
  to keep apps apart: Dokku, for one, [runs each app's processes in
  containers](https://dokku.com/docs/processes/process-management/) and can
  [limit them](https://dokku.com/docs/advanced-usage/resource-management/). Vexxel is trying the
  opposite, one server that takes source, without an image or a manifest for each app.
- **Wasm for every app.** It remains what `vexxel deploy` does by default, but it cannot run an
  existing Blood web program unchanged.

## Tradeoff

A process is not isolation: each runs as the server's user and can reach the shared key and every
app's data, and there is no [CPU or memory limit](../designs/app-limits.md). A native app has no
hostname, checks or per-app limits, and the plain door closes each connection.

## Held by

The fake tests of `pkg/apps` (`procs_tests.blood`) and the image's
[native app sample](../../README.md#native-apps): a crash, a stream, a new version and a rollback.
For apps inside the server's process, the
[native app scenarios](../../pkg/vexxeld/features/native.feature) `ID-NATIVE-01`, `02` and `04`.
Nothing tests the separation between apps.
