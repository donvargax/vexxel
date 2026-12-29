Feature: The dashboard shows each app, its logs and its traces from Devour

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

  @ID-DASH-03 @linux
  Scenario: An app's page, the logs and the traces show what its requests did
    Given a running server with a collector
    And "hello" is deployed to "alpha"
    When "/alpha/ana" answers 200 with "hi ana"
    Then the page "/apps/alpha" comes to say "Versions"
    And the page "/apps/alpha" comes to say "Serving"
    And the page "/apps/alpha" comes to say "requests, up to"
    And the page "/apps/alpha" comes to say 'class="bars"'
    And the page "/apps/alpha" comes to say 'class="two dot" d="M'
    And the page "/logs" comes to say 'value="alpha"'
    And the page "/logs" comes to say "hi ana"
    And the page "/logs?q=hi+ana" comes to say "hi ana"
    And the page "/logs?q=nothing+like+it" comes to say "No lines in the last 24 hours match."
    And the page "/logs?level=error" comes to say "No lines in the last 24 hours match."
    And the page "/traces" comes to say "GET /alpha/ana"
    And the page "/traces" comes to say "guest.run"
    And the page "/" comes to say "alpha deployed"

  @ID-DASH-04
  Scenario: Without Devour every page says it has nothing to show
    Given a running server
    And "hello" is deployed to "alpha"
    Then the page "/apps/alpha" comes to say "Devour is not answering"
    And the page "/logs" comes to say "Devour is not answering"
    And the page "/traces" comes to say "Devour is not answering"
    And the page "/apps/nobody" answers 404

  @ID-DASH-05
  Scenario: The sign-in form fits a phone, and each theme is served as chosen
    Given a running server
    And "hello" is deployed to "web"
    Then the sign-in form fits a phone
    When the browser signs in with the key
    Then every page comes in the theme the browser chose

  @ID-DASH-06
  Scenario: The versions table keeps rolled-back modules and shows each version once
    Given a running server
    And "hello" is deployed to "alpha"
    And "hog" is deployed to "alpha"
    When "alpha" is rolled back
    Then the versions table of "alpha" lists "hello" once as "Serving"
    And the versions table of "alpha" lists "hog" once as "Kept"
    When "hog" is deployed to "alpha"
    And "hello" is deployed to "alpha"
    Then the versions table of "alpha" lists "hello" once as "Serving"
    And the versions table of "alpha" lists "hog" once as "Kept"
