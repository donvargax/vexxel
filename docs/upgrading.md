# Upgrading

[Renovate](https://docs.renovatebot.com) proposes new versions (`.github/renovate.json5`): the
Blood compiler in `workspace.blood`, the Git dependencies' tags in each `package.blood`, the tools
in `mise.toml` and the workflow actions. Each lands through its own pull request once CI passes.
The committed file alone does not make Renovate run: install the Renovate App on the repository
and see a pull request open before counting on it.

Renovate cannot write `package.lock`, so a new compiler or dependency tag fails the pull request's
CI at `blood pkg fetch` and does not land by itself. Check out the pull request's branch, then:

```sh
blood pkg update
mise run ci
```

Commit `package.lock` and push. A compiler you do not have yet is installed with
`blood toolchain install X.Y.Z`.

To move a pin yourself, edit it and do the same. A new compiler can change what `blood lint` and
the generator say: read CI's output, and run `mise run generate` when the scenario tests are stale.

The image has one compiler: it builds the server, checks live edits and builds each native app. It is
the published image of the fork's `live-edit` branch that the `Dockerfile` names in `LIVE_COMPILER`,
by commit and digest, and it has to be a fork of the version `workspace.blood` pins. To move it,
change that line and nothing else: the image holds the compiler ready-built. `native/procs.sh` patches its packages, and stops when
`native/packages-procs/listen.patch` does not fit. Look that every way `pkg/http` opens a listener
is still patched. Each program's name holds the toolchain's stamp, so a server with another builds
its apps again at start. Raise the number in `program_name` (`pkg/apps/procs.blood`) when what the
server expects of a built program changed.

The compiler for apps run inside the server (`--native`) is another, which the image does not have:
the fork's published image, named in `native/suspend.pin` by its commit and digest. It is a fork of
Blood 0.0.28, which may be older than the version `workspace.blood` pins. CI builds that commit from
source with the stock Blood it forks. To move it, change both there and `base` in
`.github/scripts/native-compiler.sh`, then
carry the patches in `native/packages/` over to the fork's `std` and `pkg` at that commit;
`native/build.sh` stops when one does not fit. `sqlite-paths.patch` keeps a database that an app
opens by a relative name in the app's folder; scenario `ID-NATIVE-21` fails without it. A patch that
fits can still be wrong, and nothing says so. A request's record starts with the words of the fork's
own tasks, so look in the new `std/rt/smloop.blood`: `T_BYTES` must not have grown into the words
that `std/rt/vexxel.blood` and `pkg/apps/host.blood` keep after it, and nothing may follow a task's
`T_CARRIER` without a check, as it is 0 in a request. Raise `INTERFACE` in `pkg/apps/native.blood`
when the exports, a request's record or the shim changed, and when a fix to the patched runtime has
to reach apps already built, which each have the runtime inside: apps are then built again when the
server starts.
