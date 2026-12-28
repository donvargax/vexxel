Feature: The dashboard lists each app with its numbers from Devour

  @ID-DASH-01 @smoke @linux
  Scenario: Each app's requests and failures are on the page
    Given the app "beta" may run 2000000 instructions a request and 200000 a second
    And a running server with a collector
    And "hello" is deployed to "alpha"
    And "hog" is deployed to "beta"
    When "/alpha/ana" answers 200 with "hi ana"
    And "/alpha/bo" answers 200 with "hi bo"
    And "/beta/spin" answers 503 with "instruction limit"
    Then the dashboard shows 2 requests and 0 failed for "alpha"
    And the dashboard shows 1 requests and 1 failed for "beta"
    And the dashboard page lists "alpha"
    And the dashboard page lists "beta"

  @ID-DASH-02
  Scenario: Without Devour the apps are listed and their numbers are not
    Given a running server
    And "hello" is deployed to "alpha"
    Then the dashboard page lists "alpha"
    And the dashboard page says "Devour is not answering"
    And the dashboard page says "no data"
