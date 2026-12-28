# The live way, on the patched compiler: see live/README.md. Both drivers use the real compiler.
Feature: Changing an app through the live store

  Background:
    Given a running live server
    And the example is imported and "greet" is deployed

  @id-live-01
  Scenario: one definition changed through the server is served
    When the served deployment of "greet" is noted
    And the greeting is published as "hello again, "
    Then "/greet/ana" answers 200 with "hello again, ana"
    And "greet" serves another deployment
    And the server has counted requests for "greet"
    And the file "live/record.log" has "act=publish"
    And the file "apps/greet/audit.log" has "deploy id="

  @id-live-02
  Scenario: a refused edit leaves the store and what is served alone
    When the served deployment of "greet" is noted
    And the store's head is noted
    Then publishing a greeting that returns a number is refused with "type_mismatch"
    And the store's head has not moved
    And "greet" serves the noted deployment
    When the greeting is published as "hello again, "
    Then publishing "hello from the past, " over the noted head is refused with "conflict: definition"
    And "/greet/ana" answers 200 with "hello again, ana"

  @id-live-03
  Scenario: a private try publishes nothing, and its body publishes unchanged
    When the served deployment of "greet" is noted
    And the store's head is noted
    Then a try of the greeting "goodbye, " fails with "assert failed"
    And a try of the greeting "hello again, " passes
    And the store's head has not moved
    And "greet" serves the noted deployment
    When the body that passed is published
    Then "/greet/ana" answers 200 with "hello again, ana"

  @id-live-04
  Scenario: a publish is rolled back
    When the served deployment of "greet" is noted
    And the greeting is published as "hello again, "
    And "greet" is rolled back
    Then "greet" serves the noted deployment
    And "/greet/ana" answers 200 with "hello, ana"

  @id-live-05
  Scenario: the live acts need the shared key
    Then a live act without the key answers 401
