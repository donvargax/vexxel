Feature: An app with checks is sent traffic when it is ready and restarted when it is stuck, not when it is busy

  @ID-CHECK-01 @smoke
  Scenario: A starting app gets no traffic until its readiness check passes, and its caller is told so
    Given "web" has a "readiness" check at "/ready" every 200 ms
    And a running server
    When "hello" is deployed to "alpha"
    And "warming" is deployed to "web"
    Then "/web/ana" answers 503 with '{"error":"app.not-ready","message":"web is not ready: its readiness check has not passed yet"}'
    And the caller is told to come back in 1 second
    And "/alpha/bo" answers 200 with "hi bo"
    And "/web/ana" comes to answer 200 with "warm, 0 early"
    And the server counts at least 1 "vexxel_withheld_total" for "web"
    And the server counts at least 2 "vexxel_readiness_failures_total" for "web"

  @ID-CHECK-02 @smoke
  Scenario: An app with no checks is sent traffic at once
    Given a running server
    When "warming" is deployed to "web"
    Then "/web/ana" answers 200 with "warm, 1 early"
    And the page "/metrics" does not say "vexxel_withheld_total"

  @ID-CHECK-03 @smoke
  Scenario: A Wasm app that fails its liveness check is reported and goes on answering
    Given "web" has a "liveness" check at "/alive" every 100 ms
    And a running server
    When "warming" is deployed to "web"
    Then "/web/ana" answers 200 with "warm"
    And the page "/apps/web" comes to say "Failing"
    And "/web/ana" answers 200 with "warm"
    And the server counts 0 "vexxel_restarts_total" for "web"

  @ID-CHECK-04 @smoke @linux @native-compiler
  Scenario: A native app that fails its liveness check is started again after a wait, and its neighbour keeps answering
    Given "web" has a "liveness" check at "/alive" every 100 ms
    And the "liveness" check of "web" has "restart_ms" 1500
    And a running server
    When "hello" is deployed to "alpha"
    And a native app to check is deployed to "web"
    Then "/web/starts" answers 200 with "started 1 times"
    And "/web/jam" answers 200 with "jammed"
    And "/alpha/bo" keeps answering "hi bo" until "/web/starts" answers 503 with "the app failed its liveness check; it restarts in"
    And "/alpha/bo" keeps answering "hi bo" until "/web/starts" answers 200 with "started 2 times"
    And the server counts 1 "vexxel_restarts_total" for "web"
    And the server counts at least 3 "vexxel_liveness_failures_total" for "web"

  @ID-CHECK-05 @linux
  Scenario: The dashboard and the telemetry say when a check fails
    Given "web" has a "readiness" check at "/ready" every 1000 ms
    And "beta" has a "liveness" check at "/alive" every 100 ms
    And a running server with a collector
    When "warming" is deployed to "web"
    And "warming" is deployed to "beta"
    Then the page "/" comes to say "Not ready"
    And the page "/" comes to say "Failing"
    And the page "/api/apps" comes to say '"health":"failing"'
    And the page "/apps/beta" comes to say "exit code 1"
    And the page "/" comes to say "beta liveness check failed"
    And the page "/apps/web" comes to say "Ready"
    And the collector has a log "readiness check failed" from "web"
    And the collector has a log "liveness check failed" from "beta"
    And the collector has a log "ready" from "web"

  @ID-CHECK-06 @only-binary @linux @native-compiler
  Scenario: A native app whose liveness check stops answering is started again while its neighbour keeps answering
    Given "web" has a "liveness" check at "/pulse" every 100 ms
    And the "liveness" check of "web" has "timeout_ms" 300
    And the "liveness" check of "web" has "restart_ms" 1500
    And a running server
    When "hello" is deployed to "alpha"
    And a native app to check is deployed to "web"
    Then "/web/starts" answers 200 with "started 1 times"
    And "/web/hang" answers 200 with "hung"
    And "/alpha/bo" keeps answering "hi bo" until "/web/starts" answers 503 with "the app failed its liveness check; it restarts in"
    And "/alpha/bo" keeps answering "hi bo" until "/web/starts" answers 200 with "started 2 times"
    And the server has not been started again

  @ID-CHECK-07 @only-binary @linux @native-compiler
  Scenario: A busy native app with every worker serving a long request is not restarted
    Given "web" has a "liveness" check at "/pulse" every 100 ms
    And the "liveness" check of "web" has "timeout_ms" 200
    And the "liveness" check of "web" has "failures" 1
    And a running server
    When a native app to check is deployed to "web"
    Then "/web/pulse" answers 200 with "alive"
    And 2 requests at once for "/web/long" are all answered "long done"
    And the server counts at least 5 "vexxel_checks_busy_total" for "web"
    And the server counts 0 "vexxel_liveness_failures_total" for "web"
    And "/web/starts" answers 200 with "started 1 times"

  @ID-CHECK-08 @only-binary @linux @native-compiler
  Scenario: A native app that holds its thread or a lock for a long request is not restarted
    Given "web" has a "liveness" check at "/pulse" every 100 ms
    And the "liveness" check of "web" has "timeout_ms" 200
    And the "liveness" check of "web" has "failures" 1
    And a running server
    When a native app to check is deployed to "web"
    Then 1 requests at once for "/web/spin" are all answered "spun"
    And 1 requests at once for "/web/hold" are all answered "held"
    And the server counts 0 "vexxel_liveness_failures_total" for "web"
    And "/web/starts" answers 200 with "started 1 times"

  @ID-CHECK-09 @only-binary @linux @native-compiler
  Scenario: An operator who says how long a lock may keep the check out has the app restarted after that
    Given "web" has a "liveness" check at "/pulse" every 100 ms
    And the "liveness" check of "web" has "stuck_after_ms" 500
    And the "liveness" check of "web" has "restart_ms" 1000
    And a running server
    When a native app to check is deployed to "web"
    Then "/web/starts" answers 200 with "started 1 times"
    And 1 requests at once for "/web/hold" are all answered "the app held a lock its liveness check waited for"
    And "/web/starts" comes to answer 200 with "started 2 times"

  @ID-CHECK-10 @only-binary @linux @native-compiler
  Scenario: A native app that is slow to start gets no traffic until its startup and readiness checks pass
    Given "web" has a "startup" check at "/alive" every 200 ms
    And "web" has a "readiness" check at "/ready" every 200 ms
    And a running server
    When a native app to check is deployed to "web"
    Then "/web/early" answers 503 with "app.not-ready"
    And "/web/early" comes to answer 200 with "0 early"
    And the server counts 0 "vexxel_restarts_total" for "web"

  @ID-CHECK-11 @only-binary @linux @native-compiler
  Scenario: A check that never ends does not hold up the next deploy
    Given "web" has a "readiness" check at "/pulse" every 100 ms
    And the "readiness" check of "web" has "timeout_ms" 300
    And a running server
    When a native app to check is deployed to "web"
    Then "/web/hang" comes to answer 200 with "hung"
    And "/web/early" comes to answer 503 with "app.not-ready"
    When "warming" is deployed to "web"
    Then "/web/ana" comes to answer 503 with "its readiness check has not passed yet"
