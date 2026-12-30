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

The native compiler is another: the fork's published image, named in the `Dockerfile` by its commit
and digest. CI builds the same commit from source. To move it, change both there, then carry
`native/packages/serve.patch` over to the fork's `std` and `pkg` at that commit; `native/build.sh`
stops when the patch does not fit. Raise `INTERFACE` in `pkg/apps/native.blood` when the exports, a
request's record or the shim changed: apps are then built again when the server starts.
