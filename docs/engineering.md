# Engineering

## Tests

1. **End-to-end scenarios make up most of the tests.** Specify public behavior in Gherkin
   feature files. Give each scenario an ID so you can select and run it by ID. Commit the
   failing steps first. Before implementing the behavior, check that the step that observes
   it fails for the expected reason.
2. **Run every scenario both ways.** Run it in process with fakes and against the built
   program with real dependencies. Share one set of feature files and steps. If only one
   driver can run a scenario, tag it and keep a single copy.
3. **Test the domain with stateful property tests.** Generate sequences of commands and
   compare the result and state with a simple model after each step. Use plain input/output
   properties for pure calculations. Do not use unit tests to specify domain rules.
4. **Only five kinds of tests belong alongside scenarios.**
   - Property tests as described above.
   - One contract suite per port, run against both the fake and the real adapter. These
     are the only integration tests.
   - An example unit test in any package only with a written reason explaining what
     neither a scenario nor a property can reach.
   - A failing case found by a property test, kept as a fixed regression example.
   - Architecture checks.
5. **Use fakes by default.** Assert on outcomes and state. Hold each fake to the same
   contract as the real adapter. Use a stub for a one-off answer or an injected error.
   Allow spies only on outgoing commands and enforce that boundary with an architecture
   check. Never use mocks.
6. **Only scenarios count toward the coverage floor**, including in the domain and ports.
   Build the program once with coverage enabled and run every scenario against that build.
   Report two figures for each package and for the project as a whole. Show scenario
   coverage alone for the floor, then combined coverage from scenarios, properties,
   contract suites and examples.

### Blood

Write scenarios for [blood-bdd](https://github.com/donvargax/blood-bdd): its generator turns the
feature files into ordinary Blood tests, one in process and one against the built program. Use
`pkg/verify` for properties: a `Model` of the rules, a `Sut` over the real code, and `conform` to
drive every reachable step of the model against it (`pkg/verify`'s `property` for pure
calculations). Check that a property catches a planted bug.

Blood has no coverage report yet, so the coverage floor above applies once one exists. Until then
keep an example unit test unless a scenario or a property plainly covers it.

## Checks

`mise run ci` type-checks, lints with `blood lint`, audits the change with
[bandage](https://github.com/anveld-dev/bandage) (`mise run audit`), fails on stale scenario
tests and runs every test. `mise run pr` is the same without building or running a program: it
runs the fake tests only. CI splits the work into two tiers (see the [README](../README.md#ci)).

A test that needs a real program, file system or network must be one `blood test --list --json`
marks `process`, or it runs on pull requests as a fake.

## Dependencies

Look for an existing library before building one. Add a package with `blood pkg add` at a tag,
never a branch, and commit `package.lock`.
