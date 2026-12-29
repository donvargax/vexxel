# Native apps kept in the live store: the first deploy says `"native": true`, see live/README.md. Built only, on a compiler
# that also builds native apps (the image's).
Feature: Changing a native app through the live store

  @id-live-13 @only-binary @linux @native-compiler
  Scenario: a definition changed through the store is served natively at the next request
    Given a running native live server
    And the notes workspace is imported and "notes" is deployed natively
    Then "/notes/ana" answers 200 with "hello ana"
    And the dashboard page of "notes" says "Native" is its kind
    When the served deployment of "notes" is noted
    Then a try of the notes greeting "welcome" passes
    And "/notes/ana" answers 200 with "hello ana"
    And "notes" serves the noted deployment
    When the notes greeting "welcome" is published
    Then "/notes/ana" answers 200 with "welcome ana"
    And "notes" serves another deployment
    And the publish named the deployment "notes" serves
    And a try of the notes greeting "hi" passes
    When "notes" is rolled back
    Then "/notes/ana" answers 200 with "hello ana"
    And the store's notes greeting is "welcome"
    When "notes" is deployed again from the store
    Then "/notes/ana" answers 200 with "welcome ana"
    And the dashboard page of "greet" says "WebAssembly" is its kind
    When the server is restarted
    Then "/notes/ana" answers 200 with "welcome ana"
    When the notes greeting "howdy" is published
    Then "/notes/ana" answers 200 with "howdy ana"
    And "/greet/ana" answers 200 with "hello, ana"
    And the server has counted requests for "notes"
    And the file "apps/notes/audit.log" has "deploy id="
    And the file "live/record.log" has "act=publish"

  @id-live-14 @only-binary @linux @native-compiler
  Scenario: a native app's failed publish leaves the old version serving
    Given a running native live server with 0 runners
    And the notes workspace is imported and "notes" is deployed natively
    When the served deployment of "notes" is noted
    And the store's head is noted
    Then publishing a notes greeting that returns a number is refused with "type_mismatch"
    And the store's head has not moved
    And publishing a notes main the server cannot find is saved and not deployed
    And the store's head has moved
    And "notes" serves the noted deployment
    And "/notes/ana" answers 200 with "hello ana"
    When the notes main is published as it was
    Then publishing a second serving loop is not deployed
    And "/notes/ana" answers 200 with "hello ana"
    When a wait through a value is published
    Then the publish warns that a call holds a worker thread
    When "notes" is deployed again from the store
    Then the publish warns that a call holds a worker thread
    And "/notes/wait" answers 200 with "1"
    And "/notes/crash" answers 503 with "crashed"
    When 11 seconds pass
    Then "/notes/ana" answers 200 with "hello ana"

  @id-live-15 @only-binary @linux @native-compiler
  Scenario: without native apps turned on nothing of one is changed
    Given a running live server
    And the notes workspace is imported
    When the store's head is noted
    Then deploying "notes" natively is refused with "native apps are off"
    And the store's head has not moved
    And "greet" is deployed and answers "hello, ana"
    And deploying "absent" natively is refused with "native apps are off"
