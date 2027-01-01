# Rules for vexxel

- Aim for top performance as efficiently as possible.
- Measure before imposing any limit. Add no size, count, queue length, timeout or quota that can
  refuse work unless the project owner asked for it. Measure candidate limits and put them on the
  roadmap. At handover, name any number you picked as your own choice, what it protects and whose
  work it could interrupt.
- Anything Blood can do must be written in Blood. Before writing any new C or C++, identify exactly
  what Blood cannot do, explain why with the compiler's exact refusal, and put it to the project
  owner to decide. One file already uses those languages.
  - `live/pkg/live/shim.c`, which opens a two-way socket to a long-running compiler, because
    `std.sys.Process` waits for a command to exit.
- Write this file as plain rules, without personal quotes or private attributions.
- Run `blood guide` before writing Blood; `blood guide list` names every topic.
- Before writing or testing Blood, read [Blood's skill](https://github.com/anomalyco/blood/blob/dev/skills/blood/SKILL.md) with its references and [testing guide](https://github.com/anomalyco/blood/blob/dev/docs/guide/testing.md); for property, simulation and model tests use Blood's `pkg/verify`.
- While working, run what your change touches: `blood check`, `blood test -k <name>`,
  `blood lint`. `mise run pr` is the checks and fake tests; `mise run ci` adds the built programs.
  `.github/workflows/ci.yml` says what CI runs when.
- Write tests as [docs/engineering.md](docs/engineering.md#tests) says: scenarios first, run both
  ways, and stateful property tests for the domain.
- The three modes (Wasm apps, native apps in the server's process, native child processes) run
  exactly the same app behaviour tests with the same expectations. An exception for a mode exists
  only when the project owner approved it, and is listed with its reason in
  [.github/modes/exceptions.tsv](.github/modes/exceptions.tsv). It leaves out only what the reason
  names. Never skip a mode silently or treat a failure as expected.
- When work on native apps inside the server resumes, move `native/packages/serve.patch`, the HTTP
  hosting hook included, to the Blood fork's `suspend` branch. Use that branch's runtime and
  packages for in-process apps and stop patching them in Vexxel. Nothing moves before then.
- Every bug fix must land with a regression test that would catch the bug if it returned. Fixes to
  CI configuration are exempt.
- A change to a feature file or a step needs `mise run generate`; commit the generated test.
- Commit messages are Conventional Commits. A push to `main` that passes CI is released when a
  commit's type calls for it, and the types choose the version number
  ([Releases](README.md#releases)).
- Changes reach `main` through a pull request with green CI.

## Before public release

Seven requirements on native apps. They gate publication, not private merges.

1. The server builds an existing native Blood web app from source and serves it inside the server
   process, with its HTTP handlers unchanged.
2. The app has real SQL, an HTTP client and logging.
3. A crash in app code retires that copy, a neighbour keeps answering, and the same version starts
   again with growing delays.
4. Deploy and rollback work.
5. The README says the compiler's checks are the only separation between native apps, and that
   nobody has tested those checks against attacks.
6. A scenario on Vexxel shows a second request to the same native app answering while the first
   waits.
7. A scenario on Vexxel shows a native app deployed from the live store, one definition changed and
   tried privately, then published through the store, with the very next request showing the change.

Until the scenario of point 6 passes, the README says a native app handles one request at a time
and claims no overlap.
