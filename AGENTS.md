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
