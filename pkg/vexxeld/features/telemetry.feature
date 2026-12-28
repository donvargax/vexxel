Feature: Each app's telemetry arrives in the collector under its own name

  Background:
    Given the app "beta" may run 2000000 instructions a request and 200000 a second
    And a running server with a collector
    And "hello" is deployed to "alpha"
    And "hog" is deployed to "beta"
    And "/alpha/ana" answers 200 with "hi ana"
    And "/beta/spin" answers 503 with "instruction limit"

  @ID-TEL-01 @smoke @linux
  Scenario: Logs and traces
    Then the collector has a log "hi ana" from "alpha"
    And the collector has a span "count visit" from "alpha"
    And the collector has a log "hog got a request" from "beta"
    And the collector has a log "stopped: instruction limit" from "beta"
    And the collector has a span "guest.run" from "beta"
    And the collector has no log "hog got a request" from "alpha"
    And the collector has no log "hi ana" from "beta"

  @ID-TEL-02 @linux
  Scenario: Counters
    Then the collector counts 1 "vexxel_requests_total" for "alpha"
    And the collector counts 0 "vexxel_failed_total" for "alpha"
    And the collector counts 1 "vexxel_requests_total" for "beta"
    And the collector counts 1 "vexxel_failed_total" for "beta"
