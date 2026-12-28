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

The container image also builds a patched compiler from Blood's source at one commit, named in the
`Dockerfile`, with the patches in `live/compiler` and `native/compiler`. A new compiler pin needs
that commit moved and the patches carried over, or the image does not build.
