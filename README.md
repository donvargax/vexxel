# vexxel

A self-hosted platform for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha: none of the platform is built yet.** The packages here are a small reference
program that holds the build, the tests and CI in place until it is.

## The vexxel command

`vexxel` deploys a folder holding a Blood app to a running Vexxel, lists what is deployed and rolls
an app back. Build it, then point it at the server's control door (`--server` or `VEXXEL_SERVER`;
`http://127.0.0.1:8081` when neither is set):

```sh
blood build vexxel.main -o vexxel
```

The folder is a Blood package with a `name` and an `entry`. `vexxel` builds it to Wasm with the
`blood` on your `PATH`, so deploying needs Blood installed, and the app takes the package's name
unless you pass `--app`.

```sh
vexxel deploy examples/hello   # deployed hello 3f1c9a0b4d2e
vexxel list                    # hello 3f1c9a0b4d2e, before: 9a77e01c5b10
vexxel rollback hello          # rolled back hello 9a77e01c5b10 (was 3f1c9a0b4d2e)
```

Scripts and agents add `--json` and read one object from stdout, with the full ids:

```sh
vexxel deploy examples/hello --json
# {"schema":1,"ok":true,"app":"hello","id":"<sha256>","previous":"<sha256, or empty>"}
vexxel list --json
# {"schema":1,"ok":true,"apps":[{"app":"hello","current":"<id>","history":["<oldest>","<current>"]}]}
vexxel rollback hello --json
# {"schema":1,"ok":true,"app":"hello","id":"<now current>","previous":"<rolled away from>"}
vexxel rollback ghost --json
# {"schema":1,"ok":false,"problems":[{"rule":"app.unknown","message":"...","fix":"...","exit":1}]}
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

`.github/workflows/ci.yml` has two tiers, each on two Blood versions (the one `workspace.blood`
pins and the release before it):

| When | What runs |
| --- | --- |
| Pull request | Linux: type check, lint, audit, scenario tests' freshness, and the fake tests tagged `smoke` or reaching a changed `.blood` file. |
| Push to `main`, `ci` | Linux: the same checks and every fake test, less what a pull request's run already passed on the same tree. |
| Push to `main`, `cd` | Linux, macOS and Windows: every test, in process and against the built programs. |

A fake test starts no process; no pull request builds or runs a program. Tag a test
`@tag("smoke")`, or a scenario `@smoke`, to run it on every pull request. With none tagged, a pull
request runs every fake test.

macOS and Windows runners are GitHub's; set the repository variable `CI_RUNNER` to run the Linux
jobs on your own.

## Licence

MIT: see [LICENSE](LICENSE).

Versions of Blood, the dependencies and the tools: [docs/upgrading.md](docs/upgrading.md).
