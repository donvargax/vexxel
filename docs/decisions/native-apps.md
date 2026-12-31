# Native apps run inside the server's process

## Problem

Publishing should mean sending an app's source to a server that is already running, with many apps
sharing it ([why](../../README.md#why)). Those apps are ordinary Blood web programs, which use
packages, a database and the network. A Wasm guest on Vexxel
[can use none of them](../../README.md#what-a-hosted-app-can-do).

## Decision

The server builds a native app from its source into a library and loads it into its own process.
The app's `main` sets itself up and calls `http.serve` as usual, but no port is opened: the server
hands the app its requests. [Native apps](../../README.md#native-apps) lists what runs this way.

## Not chosen

- **A container for each app,** under a platform that starts and limits it. It is the simplest way
  to keep apps apart: Dokku, for one, [runs each app's processes in
  containers](https://dokku.com/docs/processes/process-management/) and can
  [limit them](https://dokku.com/docs/advanced-usage/resource-management/). Vexxel is trying the
  opposite, one server that takes source, without an image or a manifest for each app. Many apps in
  one server against the same apps in containers or processes under operating system limits: **not
  measured**. One app on Vexxel
  [can be slower](../../README.md#what-doesnt-yet) than the same app as its own Blood process,
  which is a different comparison.
- **Wasm for every app.** It remains what `vexxel deploy` does by default, but it cannot run an
  existing Blood web program unchanged.

## Tradeoff

The operating system no longer separates the apps. The compiler's checks are all that keeps one app
out of another and out of the server, and nobody has tested them against attacks. Native code can
reach the shared key and every app's data, a fault can
[reach past its app](crash-containment.md), and there is no [CPU or memory limit](../designs/app-limits.md).

## Held by

The [native app scenarios](../../pkg/vexxeld/features/native.feature) `ID-NATIVE-01`, `02` and
`04`. Nothing tests the separation between apps.
