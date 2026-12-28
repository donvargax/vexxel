# vexxel

A self-hosted platform for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha.** A server that hosts small apps, deploys them by hash, rolls them back and sends
their logs, traces and counters to a collector. There is no sign-in, HTTPS, dashboard or
database yet.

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
curl -X POST http://127.0.0.1:8081/control/apps/hello/rollback
```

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

`.github/workflows/ci.yml` has two tiers, both on the Blood version `workspace.blood` pins:

| When | What runs |
| --- | --- |
| Pull request | Linux: type check, lint, audit, scenario tests' freshness, and the fake tests tagged `smoke` or reaching a changed `.blood` file. |
| Push to `main`, `ci` | Linux: the same checks and every fake test, less what a pull request's run already passed on the same tree. |
| Push to `main`, `cd` | Linux, macOS and Windows (Linux only with `CI_RUNNER` set): every test, in process and against the built programs. |

A fake test starts no process; no pull request builds or runs a program. Tag a test
`@tag("smoke")`, or a scenario `@smoke`, to run it on every pull request. With none tagged, a pull
request runs every fake test.

With the repository variable `CI_RUNNER` unset, the jobs run on GitHub's runners. Set it to run
every job on your own Linux runner: `cd` then covers Linux only, and macOS and Windows are
not tested.

## Licence

MIT: see [LICENSE](LICENSE).

Versions of Blood, the dependencies and the tools: [docs/upgrading.md](docs/upgrading.md).
