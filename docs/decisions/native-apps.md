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

## Threat model

Vexxel has approved this model and plans both protections below. Neither has shipped in Vexxel.
Vexxel 0.6.0 applies neither to native app processes, which run with the server user's access. The
model was approved on 31 December 2026. That approval covers the model, not the start of work on
either protection.

### What is protected

The protections cover the other apps' data, the shared key, the [hostnames authority's
key](app-hostnames.md#threat-model) and the server's files. They also cover what the server's machine
can reach that the app did not declare, such as other hosts, the server's own ports and a cloud
metadata address.

### Who attacks

The attacker is an outsider who finds a flaw in an app its owner deployed, such as a request that
steers a path, a URL or a shell command, or a memory bug in a C library the app calls. The owner,
the operator, their machine, the code they deploy and whoever holds the shared key are trusted.

The way in is a request to the app's public door. Without these protections the attacker gains
everything the server's user has, including the key, every app's data, any host and any program.

### Planned protections

1. A kernel filter for each app's process, using seccomp and Landlock, written by
   [the fork's compiler](compiler.md) from what the app declares. Even when the attacker runs code
   inside the app, it would stop connections from an app that declared no network, the start of a
   program by an app that declared none, and file access outside what the app declared.
2. Reach rules in the app's own copy of the library, limiting it to its folder and the hosts it
   declared, with no programs. They would stop a steered path or URL from reaching another app's
   data, the key, the server's files, undeclared hosts, the server's own ports and the metadata
   address. They would not hold once the attacker runs code.

### Accepted for now

The following stay accepted even with both protections in place.

- There are no limits on CPU or memory, so an app can exhaust them.
- An app may declare too much, and anything a declared right allows stays possible. An app with
  network access can send its data anywhere.
- The app's own memory and secrets are not protected from the attacker.
- Kernel bugs are not covered.
- Native apps [inside the server's process](../../README.md#apps-inside-the-servers-process) and
  Wasm apps stay as they are.
- There is one shared key.

## Held by

The fake tests of `pkg/apps` (`procs_tests.blood`) and the image's
[native app sample](../../README.md#native-apps): a crash, a stream, a new version and a rollback.
For apps inside the server's process, the
[native app scenarios](../../pkg/vexxeld/features/native.feature) `ID-NATIVE-01`, `02` and `04`.
Nothing tests the separation between apps.
