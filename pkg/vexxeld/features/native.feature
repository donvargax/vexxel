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
    And "/web/boom" answers 503 with "the app's code trapped" from the current deployment of "web"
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
    And "/web/boom" answers 503 with "the app's code trapped" from the current deployment of "web"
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

  @ID-NATIVE-07 @smoke @only-in-process
  Scenario: A wait through a function value deploys with a warning, each time it is deployed
    Given a running server
    When a native app that waits through a function value and says "one" is deployed to "web"
    Then the reply warns of "`demo.web.nap` can wait"
    And the reply warns of "in `demo.web.page` (main.blood)"
    And "/web/ana" answers 200 with "one ana"
    When a native app that waits through a function value and says "one" is deployed to "copy"
    Then the reply warns of "`demo.web.nap` can wait"
    When a native app that says "two" is deployed to "web"
    Then the reply warns of nothing
    And "/web/ana" answers 200 with "two ana"
    When a native app that waits through a function value and says "one" is deployed to "web"
    Then the reply warns of "`demo.web.nap` can wait"
    And "/web/ana" answers 200 with "one ana"

  @ID-NATIVE-08 @only-binary @linux @native-compiler
  Scenario: The native compiler builds a wait through a function value and warns of it
    Given a running server
    When a native app that waits through a function value and says "one" is deployed to "web"
    Then the reply warns of "`demo.web.nap` can wait"
    And the reply warns of "in `demo.web.page` (main.blood)"
    And "/web/ana" answers 200 with "one ana"
    When a native app that waits through a function value and says "one" is deployed to "copy"
    Then the reply warns of "`demo.web.nap` can wait"
    When a native app that says "two" is deployed to "web"
    Then the reply warns of nothing
    And "/web/ana" answers 200 with "two ana"
    When a native app that waits through a function value and says "one" is deployed to "web"
    Then the reply warns of "`demo.web.nap` can wait"
    And "/web/ana" answers 200 with "one ana"

  @ID-NATIVE-09 @only-binary @linux @native-compiler
  Scenario: A worker route answers another request while one waits
    Given a running server
    When "hello" is deployed to "alpha"
    And a native app whose worker routes wait is deployed to "waits"
    Then the reply does not warn of "demo.web.held_byte"
    And the reply does not warn of "std.tasks.sleep"
    And "waits" answers a second request while the first waits for a byte it holds
    And "waits" answers a second request while the first waits in a function value
    And "waits" runs a function value that never waits through that same call
    And "waits" answers a second request while the first sleeps its whole time
    And "waits" ends a sleep with Cancelled, once, when its scope is cancelled
    And "waits" ends a sleep with Cancelled, once, when a parent scope is cancelled
    And "waits" ends a sleep with Cancelled, once, when it is cancelled under Tasks.Deterministic
    And "waits" flushes a file both ways and is told when a flush fails
    And "waits" takes no request of its own while one waits holding a mutex, and "alpha" still answers
    And "waits" keeps an ordinary route's requests one at a time
    And "waits" answers a request wanting a held permit after its holder, and "alpha" still answers
    And "waits" takes no request of its own while one waits in a function value holding a mutex, and "alpha" still answers
    And "waits" answers a request wanting a permit held in a function value after its holder, and "alpha" still answers
    And "waits" was started once for all of these
    And the server stops when asked, while a request of "waits" holds a permit

  @ID-NATIVE-10 @only-binary @linux @native-compiler
  Scenario: Two requests for one key of a single flight both answer
    Given a running server
    When "hello" is deployed to "alpha"
    And a native app whose worker routes wait is deployed to "waits"
    Then "waits" answers two requests for one key in turn, and "alpha" still answers
    And the server stops when asked, while a request of "waits" leads a flight

  @ID-NATIVE-11 @only-binary @linux @native-compiler
  Scenario: A wait through a call that an ordinary route shares with a worker route still warns
    Given a running server
    When a native app whose worker and ordinary routes wait through one call is deployed to "mixed"
    Then the reply warns of "in `demo.web.napped` (main.blood)"

  @ID-NATIVE-12 @only-binary @linux @native-compiler
  Scenario: A helper that starts the server needs no more than it does in Blood
    Given a running server
    When a native app with a worker pool that calls "run" from a helper of its own is deployed to "pool-run"
    And a native app with a worker pool that calls "run_on_signals" from a helper of its own is deployed to "pool-signals"
    And a native app with no worker pool that calls "run" from a helper of its own is deployed to "alone-run"
    And a native app with no worker pool that calls "run_on_signals" from a helper of its own is deployed to "alone-signals"
    Then "/pool-run/work" answers 201 with "worked"
    And "/pool-signals/work" answers 201 with "worked"
    And "/alone-run/work" answers 200 with "inline"
    And "/alone-signals/work" answers 200 with "inline"

  @ID-NATIVE-14 @only-binary @linux @native-compiler
  Scenario: A request that begins while another is in a task scope is not cancelled with it
    Given a running server
    When a native app with one worker route that sleeps in a task scope and one that sleeps in none is deployed to "scopes"
    Then "scopes" lets a request sleep on when the task scope of another, in which it began, ends
    And the server has not been started again

  @ID-NATIVE-13 @only-binary @linux @native-compiler
  Scenario: A worker that takes a mutex after resuming holds back both old and new requests
    Given a running server
    When a native app whose worker routes wait is deployed to "waits"
    Then while a resumed worker of "waits" holds a mutex, neither a ready worker nor a new request runs

  @ID-NATIVE-16 @only-binary @linux @native-compiler
  Scenario: Requests queued on a busy native lane start in arrival order
    Given a running server
    When a native app whose worker routes wait is deployed to "waits"
    Then "waits" starts 129 queued requests in order

  @ID-NATIVE-15 @only-binary @linux @native-compiler
  Scenario: A quick request reaches the same app while many workers sleep
    Given a running server
    When a native app whose worker routes wait is deployed to "waits"
    Then "waits" counts 1000 sleeping workers before any of them finishes and answers them all

  @ID-NATIVE-17 @only-binary @linux @native-compiler
  Scenario: A one-line main that fails during setup deploys and fails on the first request
    Given a running server
    When a native app whose one-line main needs a missing file is deployed to "web"
    Then "/web/ana" answers 503 with "the app's main ended without serving"

  @ID-NATIVE-18 @only-binary @linux @native-compiler
  Scenario: Requests that wait for another request's signal go on when it is given
    Given a running server
    When a native app whose worker routes wait is deployed to "waits"
    Then "waits" answers requests that wait for a channel, a latch and a flag once another request gives them
    And "waits" was started once for all of these

  @ID-NATIVE-19 @only-binary @linux @native-compiler
  Scenario: A native app that makes two calls at once goes on answering
    Given a running server
    When "hello" is deployed to "alpha"
    And a native app that makes two calls at once is deployed to "twice"
    Then "twice" answers 1000 requests, each calling "alpha" twice at once

  @ID-NATIVE-20 @only-binary @linux @native-compiler
  Scenario: A native app that makes two calls at once goes on answering on one runtime thread
    Given a running server whose runtime has one thread
    When "hello" is deployed to "alpha"
    And a native app that makes two calls at once is deployed to "twice"
    Then "twice" answers 1000 requests, each calling "alpha" twice at once

  @ID-NATIVE-21 @only-binary @linux @native-compiler
  Scenario: A database a native app opens by a relative name takes writes after a restart
    Given a running server
    When a native app that keeps notes in a database is deployed to "notes"
    Then "notes" takes the note "one" and empties the database's log
    When the server is restarted
    Then "notes" takes the note "two" and lists "one,two"
    When the server is restarted
    Then "notes" takes the note "three" and lists "one,two,three"

  @ID-NATIVE-22 @only-binary @linux @native-compiler
  Scenario: Another app answers while a native app makes its two calls on one runtime thread
    Given a running server whose runtime has one thread
    When "hello" is deployed to "alpha"
    And a native app that makes two calls at once is deployed to "twice"
    Then "alpha" answers while "twice" is asked to call it twice at once

  @ID-NATIVE-23 @only-in-process
  Scenario: What a native app holds only in memory is there after it is replaced
    Given a running server
    When a native app that saves what it holds when it stops, and says "one", is deployed to "web"
    Then "/web/hold/apricot" answers 200 with "one holds apricot"
    And "/web/saved" answers 200 with "one found nothing"
    When a native app that saves what it holds when it stops, and says "two", is deployed to "web"
    Then "/web/saved" answers 200 with "two found apricot"
