Feature: One app over its limits does not stop another

  Background:
    Given the app "beta" may run 2000000 instructions a request and 200000 a second
    And a running server
    And "hello" is deployed to "alpha"
    And "hog" is deployed to "beta"

  @ID-LIMIT-01 @smoke
  Scenario: An app that never ends is stopped, then refused while it owes
    Then "/beta/spin" answers 503 with "instruction limit" from the current deployment of "beta"
    And "/beta" answers 429 with "instruction budget spent"
    And "/alpha" answers 200 with "hi"

  @ID-LIMIT-02
  Scenario: An app that asks for too much memory fails alone
    # Its allocation is refused, and the guest then exits with an error of its own.
    Then "/beta/memory" answers 500 with ""
    And "/alpha" answers 200 with "hi"
