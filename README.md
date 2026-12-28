# vexxel

A self-hosted platform for apps written in [Blood](https://github.com/anomalyco/blood).

**Pre-alpha: none of the platform is built yet.** The packages here are a small reference
program that holds the build, the tests and CI in place until it is.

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
| Push to `main`, `cd` | Linux, macOS and Windows (Linux only with `CI_RUNNER` set): every test, in process and against the built programs. |

A fake test starts no process; no pull request builds or runs a program. Tag a test
`@tag("smoke")`, or a scenario `@smoke`, to run it on every pull request. With none tagged, a pull
request runs every fake test.

With the repository variable `CI_RUNNER` unset, the jobs run on GitHub's runners. Set it to run
every job on your own Linux runner: `cd` then covers Linux only, on both Blood versions, and
macOS and Windows are not tested.

## Licence

MIT: see [LICENSE](LICENSE).

Versions of Blood, the dependencies and the tools: [docs/upgrading.md](docs/upgrading.md).
