# Rules for vexxel

- Run `blood guide` before writing Blood; `blood guide list` names every topic.
- While working, run what your change touches: `blood check`, `blood test -k <name>`,
  `blood lint`. `mise run pr` is the checks and fake tests; `mise run ci` adds the built programs.
  `.github/workflows/ci.yml` says what CI runs when.
- Write tests as [docs/engineering.md](docs/engineering.md#tests) says: scenarios first, run both
  ways, and stateful property tests for the domain.
- A change to a feature file or a step needs `mise run generate`; commit the generated test.
- Commit messages are Conventional Commits. Nothing releases from `main` on its own.
- Changes reach `main` through a pull request with green CI.

## Before public release

Six requirements on native apps. They gate publication, not private merges.

1. The server builds and serves an existing native Blood web app from source, in its own process,
   with its HTTP handlers unchanged.
2. The app has real SQL, an HTTP client and logging.
3. A crash in app code retires that copy, a neighbour keeps answering, and the same version starts
   again with growing delays.
4. Deploy and rollback work.
5. The README says the compiler's checks are the only separation between native apps, and that
   nobody has tested those checks against attacks.
6. A scenario on Vexxel shows a second request to the same native app answering while the first
   waits.

Until the scenario of point 6 passes, the README says a native app handles one request at a time
and claims no overlap. Point 6 is not built.
