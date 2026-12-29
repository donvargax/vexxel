# Private tries on runners beside the compiler that takes writes: `--runners`, see live/README.md.
# A write that is answered while a try runs needs the real control door, so it runs built only.
Feature: Trying a change on a runner

  @id-live-06
  Scenario: a try on a runner has every accepted write and names the revision it used
    Given a running live server
    And the example is imported and "greet" is deployed
    When a definition "mark" is added to the greetings
    Then a try of a greeting that uses "mark" passes and names the store's head
    When the greeting is published as "hello again, "
    Then a try of a greeting that uses "mark" passes and names the store's head

  @id-live-07
  Scenario: a try over an older revision is refused, or tried on the head it names
    Given a running live server
    And the example is imported and "greet" is deployed
    When the store's head is noted
    And the greeting is published as "hello again, "
    Then a try over the noted head of the greeting "goodbye, " is refused with "conflict: definition"
    And a try over the noted head that adds "mark" names the store's head

  @id-live-08
  Scenario: with no runners the writing compiler tries
    Given a running live server with 0 runners
    And the example is imported and "greet" is deployed
    When the store's head is noted
    Then a try of the greeting "goodbye, " fails with "assert failed"
    And a try of the greeting "hello again, " passes
    And the store's head has not moved
    And the data folder has no runner 0

  @id-live-09 @only-binary
  Scenario: a write is accepted while a try runs on a runner
    Given a running live server
    And the example is imported and "greet" is deployed
    # The writer's first check is its cold one, which can outlast a try on a busy machine.
    And the greeting is published as "hello first, "
    When the store's head is noted
    Then the greeting "hello again, " is published while a slow try runs
    And the slow try names the noted head
    And a try of the greeting "hello once more, " passes

  @id-live-10 @only-binary
  Scenario: two runners try at once
    Given a running live server with 2 runners
    And the example is imported and "greet" is deployed
    Then two slow tries at once both pass and name the store's head
    And the data folder has a runner 1

  @id-live-11
  Scenario: an import starts a runner over
    Given a running live server
    Then a try of the greeting "goodbye, " is refused with "unchecked_path"
    And the data folder has a runner 0
    When the example is imported and "greet" is deployed
    Then a try of the greeting "hello again, " passes

  @id-live-12 @only-binary
  Scenario: a write after an import made during a try reaches that try's runner
    Given a running live server
    And the example is imported and "greet" is deployed
    And the greeting is published as "hello first, "
    When the example is imported again and the greeting "hello again, " is published while a slow try runs
    Then a try of the greeting "hello once more, " passes
