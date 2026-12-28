# vexxel

A self-hosted platform for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha, for trying out and internal testing.** It hosts small apps, deploys them by hash, rolls
them back and sends their logs, traces and counters to a collector. There is no sign-in, HTTPS,
dashboard or database yet. Do not run it where it matters, or where anyone you do not trust can
reach it: see [Limits](#limits).

## Quick start

You need Docker on x86-64 Linux, `curl`, a POSIX shell and a checkout of this repository. No image is published, so you build it
yourself; Blood does not need to be installed. From the repository's folder:

The quick start uses ports 8080 and 8081 on `127.0.0.1`. If either is taken, pick others first, for
example `export VEXXEL_PORT=18080 VEXXEL_CONTROL_PORT=18081`, and use them wherever this page names
8080 or 8081.

<!-- quick-start -->
```sh
port=${VEXXEL_PORT:-8080} control=${VEXXEL_CONTROL_PORT:-8081}
docker build -t vexxel:local .
docker run -d --name vexxel -p 127.0.0.1:$port:8080 -p 127.0.0.1:$control:8081 -v vexxel-data:/data vexxel:local
# The sample app, built into the image from examples/hello.
docker cp vexxel:/usr/share/vexxel/hello.wasm .
curl -sS --retry 10 --retry-all-errors --data-binary @hello.wasm http://127.0.0.1:$control/control/apps/hello/deploy
echo
curl -i http://127.0.0.1:$port/hello
echo
# What Devour has stored about the app.
sleep 2
docker exec vexxel devour logs --data-dir /data/devour --service hello
```

The app answers `200` with the body `hi`.

Port 8080 serves the apps; port 8081 is the control door, where apps are deployed and rolled back.
To stop, and then to remove what was stored:

```sh
docker rm -f vexxel
docker volume rm vexxel-data
```

Arguments after the image name go to `vexxeld serve`, for example `--limits /data/limits.json`.

## Limits

This is an internal build, and much of what the platform is meant to be is not there.

- **No sign-in and no HTTPS.** Anyone who reaches the control door (port 8081) can deploy, replace
  and roll back any app. The quick start publishes both ports to your own machine only; keep it
  that way. Other containers on the same Docker network can reach them too.
- Sign-in is planned around one shared key, and HTTPS on Blood's own TLS, which has not been
  audited. Neither is in this build. Blood itself is pre-alpha.
- The server and Devour run as root inside the container.
- One machine and one server process: no replication, failover or backup.
- No dashboard: logs and traces are read with the `devour` command in the container. Devour keeps
  everything it stores until you remove it.
- The image is built for x86-64 Linux only.
- **An app is a small Wasm module, not an ordinary Blood program.** Read
  [what a hosted app can do](#what-a-hosted-app-can-do), [its limits](#limits-of-each-app) and the
  server's [known limits](#known-limits) before writing one.

## The vexxel command

`vexxel` deploys a folder holding a Blood app to a running Vexxel, lists what is deployed and rolls
an app back. The folder is a Blood package with a `name` and an `entry`. `vexxel` builds it to Wasm
with the `blood` on your `PATH` (which needs LLVM's `wasm-ld` to link Wasm), and the app takes the
package's name unless you pass `--app`. It talks to the server's control door: `--server`, or
`VEXXEL_SERVER`, or `http://127.0.0.1:8081`.

### Try it

From the root of this repository, build both programs:

```sh
blood pkg fetch
blood build vexxeld.main -o vexxeld
blood build vexxel.main -o vexxel
```

Start a server with an empty data folder, and leave it running:

```sh
./vexxeld serve --data "$(mktemp -d)"
```

In another terminal, at the same root, deploy the sample, which answers `hi`. Then deploy a second
version of it, a copy changed to answer `yo`, and roll back:

```sh
./vexxel deploy examples/hello    # deployed hello <hi-id>
second=$(mktemp -d)
cp examples/hello/*.blood "$second"
sed -i.bak 's/= 104$/= 121/; s/= 105$/= 111/' "$second/main.blood"    # "hi" becomes "yo"
./vexxel deploy "$second"         # deployed hello <yo-id> (previous <hi-id>)
./vexxel list                     # hello <yo-id>, before: <hi-id>
curl http://127.0.0.1:8080/hello  # yo
./vexxel rollback hello           # rolled back hello <hi-id> (was <yo-id>)
curl http://127.0.0.1:8080/hello  # hi
```

Plain output shows the first 12 characters of an id. Rolling back needs an earlier, different
version: after a single deployment, or the same build twice, it is refused (`rollback.nothing`).

### For scripts and agents

Add `--json` to read one object from stdout, with the full ids. These continue from the commands
above, where `hello` answers `hi` again and `$second` still holds the other version:

```sh
./vexxel deploy "$second" --json
# {"schema":1,"ok":true,"app":"hello","id":"<yo-id>","previous":"<hi-id>"}
./vexxel list --json
# {"schema":1,"ok":true,"apps":[{"app":"hello","current":"<yo-id>","history":["<hi-id>","<yo-id>"]}]}
./vexxel rollback hello --json
# {"schema":1,"ok":true,"app":"hello","id":"<hi-id>","previous":"<yo-id>"}
./vexxel rollback ghost --json    # no such app: exit code 1
# {"schema":1,"ok":false,"problems":[{"rule":"app.unknown","message":"no app named ghost","fix":"Run vexxel list to see what is deployed.","exit":1}]}
```

| Exit code | Meaning |
| --- | --- |
| 0 | Done. |
| 1 | The server refused, or the build failed. |
| 75 | The server cannot be reached or is busy: try again. |
| 80 | A bad command line or folder. |
| 81 | Unknown command. |
| 82 | `blood` is missing, or the address is not a Vexxel control door. |
| 100 | An internal error. |

The control door has no sign-in yet and speaks plain HTTP: use it on the server's own machine.

## Set up

You need [mise](https://mise.jdx.dev) and [Blood](https://github.com/anomalyco/blood);
`workspace.blood` pins the compiler. Building apps to Wasm also needs LLVM's `wasm-ld` (the
`lld` package). Then:

```sh
mise trust && mise install
mise run ci   # everything CI checks, for this system; `mise run pr` for a pull request's part
```

## The server

```sh
blood build vexxeld.main -o vexxeld
(cd examples/hello && BLOOD_CPU=-mno-simd128 blood build hello.main --target wasm32-wasip1 -o hello.wasm)
./vexxeld serve --data ./data
```

and, from another terminal:

```sh
curl --data-binary @examples/hello/hello.wasm http://127.0.0.1:8081/control/apps/hello/deploy
curl http://127.0.0.1:8080/hello/ana     # hi ana
curl http://127.0.0.1:8081/control/apps
curl -X POST http://127.0.0.1:8081/control/apps/hello/rollback   # refused: rollback.nothing
```

That last request is refused with `rollback.nothing`: after one deployment there is no earlier
version to go back to. [The command's example](#try-it) deploys two versions and rolls back.

`vexxeld --help` lists the options. It has two doors, each on its own address:

- **Public** (`127.0.0.1:8080`): `GET /APP` and `GET /APP/PATH` run the app. The reply carries
  `x-deployment`, the id of what served it. It is 500 when the app exits with an error, 503 when
  the server stops it (instructions, a fault), 429 when the app is over its limits and 404 when
  no app has the name.
- **Control** (`127.0.0.1:8081`): deploy (the module is the request's body), roll back, list and
  `GET /metrics`. **It asks for no key: anyone who can reach it can replace any app.** Keep it on
  loopback.

A deploy names the module by the SHA-256 of its bytes and points the app at it; a rollback
points it back at what it served before. An app's name is 1 to 64 of `a-z`, `0-9` and `-`, not
starting with `-`. A refused act answers `{"error": RULE, "message": ...}`. Each act is written
to `DATA/apps/APP/audit.log`.

### What a hosted app can do

An app is a Wasm module that the server interprets in its own process. Each request starts it
afresh, and it can call only these, imported from `env` with `extern service`
([the sample](examples/hello/main.blood) shows how):

| Function | What it does |
| --- | --- |
| `request_read` | Reads the path after the app's name. |
| `respond` | Sets the reply's body. |
| `log_line`, `log_at` | Writes a log line, at info or at a level from 0 (debug) to 3 (error): the first 20 of a request, 256 bytes each. |
| `span_start`, `span_end` | Opens a span inside the request's, and closes the innermost one. |
| `kv_get`, `kv_put` | A small store of the app's own: keys up to 256 bytes. |

It also gets WASI's `proc_exit` and `fd_write` (what it prints becomes log lines), and nothing
else: a deploy that imports anything more is refused.

**Blood's ordinary packages and services are not available to an app.** No `http`, no network,
no files, no environment, no clock, no randomness, no tasks or threads, no database, no `log`
package. It cannot read a request's method, headers, query or body, set a status or a header, or
call another app. Build it with `BLOOD_CPU=-mno-simd128`: the interpreter has no SIMD, and no
floating-point arithmetic.

### Limits of each app

`--limits FILE` names a JSON file; what it leaves out keeps the default.

```json
{"default": {"slots": 2}, "apps": {"hello": {"fuel": 5000000, "fuel_per_sec": 20000000}}}
```

| Key | Default | Limits |
| --- | --- | --- |
| `fuel` | 20,000,000 | Instructions one request may run, host calls included. |
| `fuel_per_sec` | 100,000,000 | Instructions a second. A request let in may run its whole `fuel`; what it overspends is owed, and the app is refused until that is paid. |
| `max_pages` | 64 | Memory, in 64 KiB pages. |
| `slots` | 2 | Requests running at once. The server runs 4 at once in all. |
| `kv_keys`, `kv_value` | 32, 4096 | Keys in the store, and bytes in a value. |
| `max_wasm` | 262,144 | Bytes in a module. |
| `max_deployments` | 32 | Modules kept. |

### Telemetry

With `--devour http://127.0.0.1:4318` the server sends each app's logs and traces to
[Devour](https://github.com/fahmiirsyadk/devour) (or another OTLP/HTTP collector) with the app's
name as the service. The counters on `/metrics` (requests, failures, refusals, instructions,
time, peak memory, each labelled `app`) reach Devour when it scrapes them; start it with
`devour serve --uptime up.json`, where `up.json` is:

```json
{"allow_private_addresses": true,
 "scrape": [{"name": "vexxel", "url": "http://127.0.0.1:8081/metrics", "every_seconds": 15}]}
```

### Known limits

- Apps share the server's process. The interpreter does not validate a module, so a module no
  compiler would write could stop the whole server.
- Apps share 4 request threads: a few apps running long together delay the others.
- Telemetry waiting for a collector that is away is kept in memory **with no bound**, and is lost
  if the server is killed or stops while the collector is still away (it tries for 2 seconds).
  A batch can arrive twice if an answer is lost. Nothing caps the spans an app opens.
- Counters and fuel budgets start again when the server restarts.
- Trace ids are seeded from the clock, so they can be guessed.
- Deployments and the key-value store are plain files, written without syncing to disk.
- The server has been exercised on Linux; macOS and Windows have not been tried.

## Layout

| Folder | What it is |
| --- | --- |
| `pkg/` | One folder per package. `workspace.blood` takes them all. |
| `pkg/vexxeld/` | The server: its two doors, telemetry, counters and scenarios. |
| `pkg/vexxeldgen/` | Writes the scenario tests of `vexxeld`. |
| `pkg/apps/` | Deployments, rollback, each app's limits, and the runner that executes a module. |
| `pkg/wasm/` | The Wasm interpreter. |
| `examples/hello/` | The sample app. |
| `testdata/` | Apps only the scenarios deploy. |

## Packages

`blood new pkg/NAME` adds a package (`--lib` for a library); delete the folder to remove it,
then run `blood pkg lock`. Nothing else lists packages.

CI and `mise run ci` find what they need by convention:

- a package with `entry:` in its `package.blood` is a program: it is built, and its path is in
  `<PACKAGE>_BIN` for the tests (`my-tool` gives `MY_TOOL_BIN`);
- a package whose name ends in `gen` writes another package's scenario tests:
  `mise run generate` runs it, and CI fails when what it writes is stale.

## Releases

There is no release yet, and a push to `main` does not make one.

## CI

`.github/workflows/ci.yml` has one job for the image, and two tiers, both on the Blood version
`workspace.blood` pins:

| When | What runs |
| --- | --- |
| Pull request and push to `main`, `image` | Linux: the container image builds and runs the [quick start](#quick-start). Skipped while `CI_RUNNER` is set. |
| Pull request | Linux: type check, lint, audit, scenario tests' freshness, and the fake tests tagged `smoke` or reaching a changed `.blood` file. |
| Push to `main`, `ci` | Linux: the same checks and every fake test, less what a pull request's run already passed on the same tree. |
| Push to `main`, `cd` | Linux, macOS and Windows (Linux only with `CI_RUNNER` set): every test, in process and against the built programs. |

A fake test starts no process; no test on a pull request builds or runs a program. Tag a test
`@tag("smoke")`, or a scenario `@smoke`, to run it on every pull request. With none tagged, a pull
request runs every fake test.

With the repository variable `CI_RUNNER` unset, the jobs run on GitHub's runners. Set it to run
every job on your own Linux runner: `cd` then covers Linux only, and macOS and Windows are
not tested. `image` needs Docker and is then skipped.

## Licence

MIT: see [LICENSE](LICENSE).

Versions of Blood, the dependencies and the tools: [docs/upgrading.md](docs/upgrading.md).
