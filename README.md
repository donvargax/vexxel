# vexxel

A self-hosted platform for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha: none of the platform is built yet.** The packages here are a small reference
program that holds the build, the tests and CI in place until it is.

## The vexxel command

`vexxel` deploys a folder holding a Blood app to a running Vexxel, lists what is deployed and rolls
an app back. The folder is a Blood package with a `name` and an `entry`. `vexxel` builds it to Wasm
with the `blood` on your `PATH`, and the app takes the package's name unless you pass `--app`. It
talks to the server's control door: `--server`, or `VEXXEL_SERVER`, or `http://127.0.0.1:8081`.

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
`workspace.blood` pins the compiler. Then:

```sh
mise trust && mise install
mise run ci   # everything CI checks, for this system; `mise run pr` for a pull request's part
```

## Layout

| Folder | What it is |
| --- | --- |
| `pkg/` | One folder per package. `workspace.blood` takes them all. |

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
