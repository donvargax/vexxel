# vexxel

A self-hosted platform for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha, for trying out and internal testing.** Do not run it where it matters, or where anyone
you do not trust can reach it: see [Limits](#limits).

## Quick start

You need Docker, `curl` and a checkout of this repository. No image is published, so you build it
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

**Access and safety**

- There is no sign-in and no HTTPS. Anyone who reaches port 8081 can deploy, replace and roll back
  any app. The quick start publishes both ports to your own machine only; keep it that way. Other
  containers on the same Docker network can reach them too.
- Sign-in is planned around one shared key, and HTTPS on Blood's own TLS, which has not been
  audited. Neither is in this build.
- Vexxel is written in Blood, which is itself pre-alpha.
- The server and Devour run as root inside the container.

**What an app can do**

- An app is a WebAssembly module, run by an interpreter inside the server, not native code.
- It gets only the functions the server hands it. Ordinary Blood packages that need files, the
  network or other services of the system do not work in it, and it cannot call out.
- Of a request it sees the path, not the method, headers or body. It answers with a body; the
  status is 200, or 500 when it exits with an error.
- Its storage is a small key-value store. There is no database.
- By default an app keeps at most 32 deployments of 256 KiB each, runs 2 requests at once and has
  4 MiB of memory; requests over its budget are refused.

**Running it**

- One machine and one server process. There is no replication, failover or backup.
- There is no dashboard. Logs and traces are read with the `devour` command in the container.
- Telemetry waits in the server's memory while Devour cannot be reached, with no bound, and is lost
  if the server is killed. Devour keeps everything it stores until you remove it.
- The image is built for x86-64 Linux only.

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

`.github/workflows/ci.yml` has one job for the image, and two tiers, each on two Blood versions (the one `workspace.blood`
pins and the release before it):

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
every job on your own Linux runner: `cd` then covers Linux only, on both Blood versions, and
macOS and Windows are not tested. `image` needs Docker and is then skipped.

## Licence

MIT: see [LICENSE](LICENSE).

Versions of Blood, the dependencies and the tools: [docs/upgrading.md](docs/upgrading.md).
