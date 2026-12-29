Feature: Native apps are built from their source and served by version

  @ID-NATIVE-01 @smoke @only-in-process
  Scenario: A native app is deployed and rolled back beside a Wasm one
    Given a running server
    When "hello" is deployed to "alpha"
    And a native app that says "one" is deployed to "web"
    Then "/web/ana" answers 200 with "one ana"
    And "/alpha/bo" answers 200 with "hi bo"
    When a native app that says "two" is deployed to "web"
    Then "/web/ana" answers 200 with "two ana"
    And the dashboard page of "web" says "Native" is its kind
    And the dashboard page of "alpha" says "WebAssembly" is its kind
    And "web" has 2 deployments and serves its latest
    And a native app that does not build is refused for "web" with 400 "module.invalid"
    And "/web/ana" answers 200 with "two ana"
    And "/web/boom" answers 503 with "the app's code trapped"
    And "/alpha/bo" answers 200 with "hi bo"
    And "/web/ana" answers 200 with "two ana"
    And "web" sends back a body of 3000000 bytes
    When a native app that says "large" in 9000000 bytes of source is deployed to "web"
    Then "/web/ana" answers 200 with "large ana"
    When "web" is rolled back
    Then "/web/ana" answers 200 with "two ana"
    When "web" is rolled back
    Then "/web/ana" answers 200 with "one ana"
    And "/alpha/bo" answers 200 with "hi bo"

  @ID-NATIVE-02 @only-binary @linux @native-compiler
  Scenario: The server builds a native app from its source and serves it
    Given a running server
    When "hello" is deployed to "alpha"
    And a native app that says "one" is deployed to "web"
    Then "/web/ana" answers 200 with "one ana"
    When a native app that says "two" is deployed to "web"
    Then "/web/ana" answers 200 with "two ana"
    And "web" lists 2 deployments
    When a native app whose main can fail, that says "three", is deployed to "beta"
    Then "/beta/ana" answers 200 with "three ana"
    And a native app that does not build is refused for "web" with 400 "module.invalid"
    And "/web/boom" answers 503 with "the app's code trapped"
    And "/alpha/bo" answers 200 with "hi bo"
    And "/web/ana" answers 200 with "two ana"
    And "web" sends back a body of 3000000 bytes
    When a native app that says "large" in 9000000 bytes of source is deployed to "web"
    Then "/web/ana" answers 200 with "large ana"
    When "web" is rolled back
    Then "/web/ana" answers 200 with "two ana"
    When "web" is rolled back
    Then "/web/ana" answers 200 with "one ana"
    And "/alpha/bo" answers 200 with "hi bo"

  @ID-NATIVE-03 @only-binary @linux @native-compiler
  Scenario: A native app that segfaults is started again after a wait, and nothing else stops
    Given a running server
    When "hello" is deployed to "alpha"
    And a native app that says "one" is deployed to "web"
    Then "/web/count" answers 200 with "1"
    And "/web/count" answers 200 with "2"
    And "/web/crash" crashes "web", which is then held for 10 seconds
    And the server has not been started again
    And "/alpha/bo" answers 200 with "hi bo"
    When 11 seconds pass
    Then "/web/count" answers 200 with "1"
    And "/web/crash" crashes "web", which is then held for 20 seconds
    When a native app that says "two" is deployed to "web"
    Then "/web/ana" answers 200 with "two ana"
    When "web" is rolled back
    Then "/web/ana" answers 200 with "one ana"
    And "/web/count" answers 200 with "1"
    And "/alpha/bo" answers 200 with "hi bo"
    And the server has not been started again


  @ID-NATIVE-04 @only-binary @linux @native-compiler
  Scenario: A native app that listens itself in a supported way is served, and several loops are not
    Given a running server
    When a native app that listens with listen_on and serve_on is deployed to "pair"
    Then "/pair/ana" answers 200 with "listened ana"
    When a native app that binds its server and has a worker pool is deployed to "pool"
    Then "/pool/health" answers 200 with "up"
    And "/pool/work" answers 201 with "worked"
    And "/pool/events" answers 501 with "no streams"
    And a native app with several serving loops is refused for "loops" with the advice to use one
    When a native app whose package leaves a folder unloaded is deployed to "tools"
    Then "/tools/ana" answers 200 with "one ana"
    And "/pair/ana" answers 200 with "listened ana"
