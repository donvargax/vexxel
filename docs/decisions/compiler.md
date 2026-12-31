# One compiler, a fork of Blood, builds the server and the apps

## Problem

Changing an app one definition at a time needs a compiler that keeps the source and stays running,
which stock Blood does not have. Two compilers in one server are two things to move together.

## Decision

The image has one compiler, [a fork of Blood](https://github.com/donvargax/blood) with the commands
that edit a kept source store. It builds the server, checks and tries the
[live way](../../live/README.md)'s edits, and builds each native app. It does not turn waiting calls
into state machines: a native app is [a process of its own](native-apps.md), where a waiting task
takes an operating system thread as in any Blood program.

Which compiler builds an app depends on how it gets to the server:

- A live app, native or Wasm, and a native app sent with `vexxel deploy --native` are built by the
  server's compiler. The live way's edits are checked by one running copy of it and tried by others;
  a native app is built by a command of its own each time, with a store and a cache for each app.
- A Wasm app sent with `vexxel deploy` is built on the sender's machine, with the `blood` found
  there.

The [Dockerfile](../../Dockerfile) names it in `LIVE_COMPILER`: the published image of the fork's
`live-edit` branch, by commit and digest.

Apps run inside the server's process (`--native`, not in the image) need the fork that makes state
machines, named in [native/suspend.pin](../../native/suspend.pin). CI builds it for that way's tests.

## Not chosen

- **The state-machine compiler for native apps**, which the image used before, for live editing and
  for the libraries of apps run inside the server, with the server built by stock Blood. State
  machines let a waiting request leave its thread to another inside one server, which a process for
  each app has no use for.
- **Stock Blood** to build apps and the fork only for the live way: two compilers, and an app that
  passes a try could fail its build.

## Tradeoff

Vexxel depends on a fork that trails Blood's releases and carries its own patches over the packages
([for processes](../../native/packages-procs/listen.patch), [for the server's
process](../../native/packages/serve.patch)). Moving a pin means
[carrying them over](../upgrading.md), and a patch that applies can still be wrong.

## Held by

The [live way's scenarios](../../live/README.md#tests), the image's
[native app sample](../../README.md#native-apps), and for the server's process the
[native app scenarios](../../pkg/vexxeld/features/native.feature) tagged `native-compiler`.
