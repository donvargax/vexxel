# The live way

A second way to run an app on Vexxel, beside `vexxel deploy`. The app's code is kept in a store
inside the server. A person or an agent changes one definition at a time, a compiler that stays
in the server checks the whole program, and what is published is built and deployed by hash, with
the same limits, record, telemetry, sign-in and rollback as a push.

It needs [the compiler](../docs/decisions/compiler.md) the server is built with, a fork whose
store-editing commands stock Blood does not have. The container image comes with it and runs the live
way: see the [quick start](../README.md#change-an-app-the-live-way). Everything for it is in this folder, plus one hook in the
server (`pkg/vexxeld/source.blood` and `POST /control/more/{op}`), which does nothing without it.
Built from source, `blood build vexxeld.main` with that compiler makes the server without it; the server
with the live way is built from here.

> [!WARNING]
> **A live store written on Blood 0.0.28 does not open on Blood 0.0.29, and the server exits as it
> starts.** Do not start a newer image or server on that data: export your live edits with the old
> one first ([upgrade a live store](../docs/upgrading.md#a-server-with-a-live-store-from-blood-0028-to-0029)).

## Build

The image does all of this itself (see the [Dockerfile](../Dockerfile)). By hand, on x86-64 Linux,
from the checkout, with Docker to copy the compiler out of its image:

```sh
# A new folder, outside the checkout, for all that follows.
work=$(mktemp -d)
# LLVM: a 2 GB download. See the top of each script for what it needs.
sh native/llvm.sh "$work/llvm" && export PATH="$work/llvm/bin:$PATH"
# The compiler, from the image the Dockerfile names, by way of a container that never starts.
image=$(sed -n 's/^ARG LIVE_COMPILER=//p' Dockerfile)
id=$(docker create "$image" true) && { docker cp "$id":/opt/blood-suspend "$work/compiler"; docker rm "$id"; }
# What the server is given: the compiler with its packages patched for apps that run as processes.
COMPILER="$work/compiler" sh native/procs.sh "$work/procs"
# The server with the live way, built by the same compiler.
PATH="$work/compiler:$PATH" sh live/workspace.sh "$work/server" pkg fetch
PATH="$work/compiler:$PATH" sh live/workspace.sh "$work/server" build live.main --release -o ../vexxeld-live
# Serve: vexxeld's own options, and the compiler, both ways it is used. The data folder holds the key.
echo "data folder: $work/data"
"$work/server/vexxeld-live" serve --data "$work/data" --compiler "$work/procs/blood" --procs "$work/procs"
```

The server also needs what a Wasm build needs: `clang` and `wasm-ld`.

`workspace.sh` copies the server's packages and these into one workspace under `DIR/ws`, because
a Blood workspace cannot hold folders outside its own. Run it again after an edit.

## Use

Every act is `POST /control/more/{op}` on the control door, over HTTPS with the shared key
(`Authorization: Bearer ...`, the key is in `DATA/key`).

From the repository's folder, with a server started as above:

```sh
data=/the/data/folder   # the one the server printed above
{ printf 'Authorization: Bearer '; cat "$data/key"; } > "$data/header"
live() { curl --cacert "$data/tls/ca.pem" -H @"$data/header" --data-binary "$2" "https://127.0.0.1:8081/control/more/$1"; }
live import '{"app":"","file":"","label":"","dir":"'"$PWD"'/live/examples/greet"}'
live deploy '{"app":"greet","file":"","label":"","dir":""}'
change='{"base":"","targets":["greetcore"],"ops":[{"kind":"update","file":"greetcore/text.blood","label":"pub fn greeting","after":"","text":"pub fn greeting() -> str { \"hello there, \" }\n"}]}'
live try "$change"
live publish "$change"
curl http://127.0.0.1:8080/greet/ana     # hello there, ana
```

| `op` | Body | Does |
| --- | --- | --- |
| `import` | `{"app":"","file":"","label":"","dir":"/path/on/the/server"}` | Reads a workspace of apps into the store. This is how apps are created. |
| `deploy` | `{"app":"greet","file":"","label":"","dir":""}` | Builds an app from the store and deploys it, a [native app](#native-apps) from its source. |
| `head` | none | The store's revision. |
| `check` | none | Checks the whole program. |
| `list`, `read` | as `import`, with `file` and `label` | A file's definitions, and one definition's text. |
| `try` | a change, below | Checks the change and runs the tests of `targets`, privately. Nothing is published. |
| `publish` | a change | Applies all of it or none, then builds and deploys each app it touches. |

A change is the same body for `try` and `publish`, so what passed is what gets published. `publish` checks the
whole program but runs no tests, and does not ask whether the change was tried: run `try` first.

`kind` is `create`, `update` or `delete` (and `after` places a new definition). `base` is the
revision the change was written against, or `""` for the head. A stale write to the same
definition is refused with 409 and what the definition holds now. A change that fails the check
is refused with 409, and the store and what is served stay as they were.

Roll back and list as for any app: `vexxel rollback APP` and `vexxel list` (see the main README).

An app is what a pushed app is (see the main README), written as two packages: `NAMEcore` holds
its logic and tests, and `NAME` is the Wasm guest around it. [`examples/greet`](examples/greet)
is one. The split is needed because the guest's link flag breaks a test's link.
A publish deploys as a push does, so a declared [database shape](../README.md#an-apps-data) is
handled the same way. Tried once by hand: publishing a changed shape of a store app that had written
a row copied the file first and kept the row. No scenario covers it.

## Native apps

A [native app](../README.md#native-apps) is an ordinary Blood web program that the server builds
from source and runs as a process of its own, or, with `--native`,
[inside its own process](../README.md#apps-inside-the-servers-process). Say so once, on the app's
first `deploy`:

```sh
live deploy '{"app":"notes","file":"","label":"","dir":"","native":true}'
```

The server remembers it (`DATA/live/native-apps`), so later publishes and deploys of `notes`, after
a restart too, build it natively. `"native": false` makes it a Wasm app again. An app not marked is
a Wasm app, as above. No file of the project says it.

The app is the package whose `name` is the app's name, with the packages of the store it depends
on, directly or not (`deps` and `test_deps`). [`testdata/notes`](testdata/notes) is an example:
`notes` has the program's `main` and depends on `noteslib`. A change to a package that two native
apps have deploys both. Packages from Blood come with the server; others, from Git say, cannot be
fetched, as for a pushed native app.

`import`, `try`, `publish`, `deploy` and `vexxel rollback` work as for any app. The server needs
`--procs DIR` (the image has it) or `--native DIR` and, as `--compiler`, the compiler in that same
folder. Without either, a publish or deploy that would build a native app is refused and nothing is
changed.

A `publish` saves the edit, then deploys each app it touches. The answer has a line for the save,
then one for each app: the `revision` saved, the source's `id`, the `previous` and `current`
deployment, the time the deploy took in `ms`, any `warning`, and `error`. An app that fails to build
keeps its old version serving, and its line says `saved, deployment failed`: publish a fix, or
`deploy` again. A `try` runs the tests privately and replaces nothing; it cannot promise that the
native build will succeed. With `--procs` an app that does not start says `saved, deployment
failed: start.failed`, and its old version serves again ([what a switch does](../README.md#native-apps)).
With `--native`, the answer says
the version switched: a failure to start shows on the next request. Several apps switch one at a
time, with no group rollback. A rollback changes what runs, not the store.

The server gives the compiler its copy of the packages Blood ships, to check without a network a
workspace that takes any. They are in the compiler's working folder, never in the store. Such a
workspace needs a `workspace.blood` with the grants its apps need. Its first check takes minutes
and about 3 GiB of memory, for the writing compiler and for each runner.

## Runners

A `try` runs on a runner, a second compiler beside the one that takes writes, so it does not make
a write wait. `--runners N` says how many there are, for all apps together: one unless you say
otherwise. `--runners 0` has none, and the writing compiler runs tries, so other control requests
wait for them. In the container, add it to the image's arguments: `docker run ... $image --runners 2`.

- Every `try` answer names the code it was tried on, in a `revision=` line: the store's head as
  the runner had it, with every write answered before the try was sent. A `base` older than that
  is applied over it, or refused.
- A runner starts at its first try, from a copy of the store in `DATA/live/runners/`, and replays
  each later write before a try. An `import` starts it over.
- Up to N tries run at once; more wait their turn. None is refused for waiting, unless the server is
  started with `--max-tries M` (no default): then M tries are taken at once, those waiting included,
  and one over that is answered 503. 0 takes none. With `--runners 0` it does nothing.
- Each runner holds its own compiler's memory and its own build cache. Its first try is slow.
- A runner whose compiler dies answers 503 until the next `import` or a restart of the server.

## Who can do what

**The shared key now also runs code on the server itself.** A pushed app runs inside the Wasm
sandbox, unless it is a [native app](../README.md#native-apps): one deployed with
`vexxel deploy --native` runs as the server's user. Here, `try` builds and runs the named
tests as ordinary native programs on the server, and `import` reads any folder the server can read.
Whoever holds the key can do anything the server's user can.

## Tests

```sh
sh live/test.sh DIR ~/live-compiler/blood              # the scenarios, both ways
sh live/test.sh DIR ~/live-compiler/blood --generate   # after a change to the feature or steps
```

The image build runs them, with the compiler the image ships, and fails when one fails; the ones
that need a native app are skipped there, as they want the folder of `native/build.sh`. CI's `cd`
job runs those, with that folder.

## Known limits

- The control door answers one request at a time, except a `try` on a runner, so other control
  requests wait while the writing compiler works. Public requests do not wait.
- Blood's HTTPS server gives a connection 10 seconds to finish its handshake. One that is half way
  when the control door gets busy for longer than that is reset, and the request has to be sent
  again. A `try` on a runner does not keep the door busy.
- A test case that runs longer than 30 seconds is stopped, by Blood's test runner.
- A rollback moves what is served only. The store keeps the newer code, so the next publish
  ships it again.
- A change that passes the check but then fails to build stays in the store while the old version
  is served. The answer says `saved, deployment failed`, with status 500 for a Wasm app that did
  not build (no test exercises this) and the deploy's own status for a native one.
- A native app's build takes minutes, and other control requests wait for it.
- Apps are created only by `import`. Manifests cannot be edited through the server. Before
  upgrading a store, read [the upgrade notes](../README.md#from-blood-0025-to-0028).
- A stale write is detected only when the same definition changed: there is no read check.
- One compiler takes the writes for all apps, with no cap on its memory and no timeout. In earlier measurements, small apps took a few
  hundred MiB, and about 1.5 GiB at the peak of a first build. If it dies, restart the server.
- A first Wasm build takes about 20 seconds with a cold cache.
- The compiler is a fork of v0.0.30. Later Blood has removed the server that its live way builds on.
- `try` and `publish` print the compiler's own report as text, not a structured answer.
- One compiler serves live and native apps, so its loop checks are compiled into live apps too.
