# Native and live apps are built by a fork of Blood

## Problem

An app that waits, for a socket or a sleep, holds the thread it runs on. The server runs many apps
on a few threads. Changing an app one definition at a time also needs a compiler that keeps the
source and stays running.

## Decision

Native apps and the [live way](../../live/README.md) use [a fork of
Blood](https://github.com/donvargax/blood). Its compiler turns calls that can wait into state
machines, which can be set aside and resumed, and it has the commands that edit a kept source
store.

Which compiler builds an app depends on how it gets to the server, not only on its kind:

- A live app is built by the server's resident compiler, the fork, whether it is native or Wasm.
  The sample `greet` is a live Wasm app.
- A native app sent with `vexxel deploy --native` is built by the server's fork.
- A Wasm app sent with `vexxel deploy` is built on the sender's machine, with the `blood` found
  there.

The image's server and its sample `hello.wasm` are built with stock Blood. The
[Dockerfile](../../Dockerfile) names both compilers.

## Not chosen

- **Stock Blood**, the simplest choice, which gives each waiting task an operating system thread.
  On Vexxel the two are **not measured** against each other. A related measurement, on a plain
  program and not a hosted app: [200 sleeping jobs took 202 threads with stock and 2 to 9 with the
  fork](https://github.com/donvargax/blood/blob/467d0cdbca0228ca41e3e22d305bea4a467859d2/README.md#case-results).
- **State machines made by a C++ pass at link time**, which Vexxel used before. It needed a C++
  compiler, LLVM's development files and a second plugin for libraries, and had to work out again,
  after Blood's compiler had finished, which code could wait
  ([the fork's record](https://github.com/donvargax/blood/blob/3db19e7f/docs/suspend-decisions/waiting-tasks.md)).

## Tradeoff

- Vexxel depends on a fork that trails Blood's releases, and carries
  [its own patch](../../native/packages/serve.patch) over the fork's packages. Moving the pin means
  [carrying the patch over](../upgrading.md), and a patch that applies can still be wrong.
- Building the compiler from source takes [much memory and time](../../README.md#native-apps).
- The fork's compiler-made state machines [served fewer requests a second than the C++
  pass](https://github.com/donvargax/blood/blob/467d0cdbca0228ca41e3e22d305bea4a467859d2/README.md#all-four-builds-in-alternating-order)
  in its comparison.

## Held by

The [native app scenarios](../../pkg/vexxeld/features/native.feature) tagged `native-compiler`, and
the [live way's scenarios](../../live/README.md#tests).
