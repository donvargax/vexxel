Feature: Apps served side by side, deployed and rolled back

  @ID-SERVE-01 @smoke
  Scenario: Two apps in one server are told apart
    Given a running server
    When "hello" is deployed to "alpha"
    And "hog" is deployed to "beta"
    Then "/alpha/ana" answers 200 with "hi ana"
    And "/beta" answers 200 with "hog here"
    And "/gamma" answers 404 with "app.unknown"

  @ID-SERVE-02 @smoke
  Scenario: A browser shows the text of an app that names no type
    Given a running server
    When "hello" is deployed to "web"
    Then "/web/ana" answers 200 with "hi ana"
    And "/web/ana" is sent as "text/plain; charset=utf-8"

  @ID-SERVE-03
  Scenario Outline: An app names what it returns
    Given a running server
    When "page" is deployed to "web"
    Then "<path>" answers 200 with "<body>"
    And "<path>" is sent as "<type>"

    Examples:
      | path          | body         | type                      |
      | /web          | <h1>page</h1> | text/html; charset=utf-8  |
      | /web/json     | [1]          | application/json          |
      | /web/unusable | <h1>page</h1> | text/plain; charset=utf-8 |

  @ID-SERVE-04
  Scenario: Bytes that are not text are sent as they are
    Given a running server
    When "page" is deployed to "web"
    Then "/web/bytes" answers with the bytes "0 255 254 128 65"
    And "/web/bytes" is sent as "application/octet-stream"

  @ID-REQUEST-01 @smoke
  Scenario: An app reads the whole request and writes the whole reply
    Given a running server
    When "echo" is deployed to "web"
    Then a "POST" of "/web/things?color=red&n=2" with header "x-name: ana" and body "hello body" answers 201 with "POST path=things query=color=red&n=2 name=ana body=hello body"
    And a "POST" of "/web" is answered with the header "x-echo" set to "POST"
    And a "POST" of "/web" is answered with the header "set-cookie" set to "a=1 | b=2"
    And "/web/headers" with header "x-name: bo" answers with a line "x-name: bo"
    And a "GET" of "/web/interim" with header "" and body "" answers 200 with "still 200"
    And a POST of "/web" with 100000 bytes of body answers 201 with all of them

  @ID-REQUEST-02
  Scenario Outline: An app is given every method the public door forwards
    Given a running server
    When "echo" is deployed to "web"
    Then a "<method>" of "/web" with header "" and body "<body>" answers 201 with "<method> path= query= name=(none) body=<body>"

    Examples:
      | method  | body |
      | GET     |      |
      | PUT     | p    |
      | PATCH   | q    |
      | DELETE  |      |
      | OPTIONS |      |

  @ID-REQUEST-03
  Scenario: An app that reads only the path still answers, whatever the method
    Given a running server
    When "hello" is deployed to "web"
    Then "/web/ana" answers 200 with "hi ana"
    And a "POST" of "/web/ana" with header "x-name: bo" and body "ignored" answers 200 with "hi ana"

  @ID-DEPLOY-01 @smoke
  Scenario: A rollback serves what was served before
    Given a running server
    When "hello" is deployed to "web"
    And "hog" is deployed to "web"
    Then "/web" answers 200 with "hog here"
    And "web" has 2 deployments and serves its latest
    When "web" is rolled back
    Then "/web" answers 200 with "hi"
    And "web" has 1 deployments and serves its latest

  @ID-DEPLOY-02
  Scenario Outline: An act the server will not do says why
    Given a running server
    When "hello" is deployed to "web"
    Then a <act> of "<app>" is refused with <status> "<rule>"
    And "/web" answers 200 with "hi"

    Examples:
      | act                 | app     | status | rule             |
      | rollback            | web     | 409    | rollback.nothing |
      | rollback            | missing | 404    | app.unknown      |
      | deploy of no module | web     | 400    | module.invalid   |
      | deploy              | Not_OK  | 400    | app.name-invalid |

  @ID-DEPLOY-03
  Scenario Outline: The audit log records a refusal even before the first deployment
    Given a running server
    When "hello" is deployed to "web"
    Then a <act> of "<app>" is refused with <status> "<rule>"
    And the audit log of "<app>" says "<verb> refused=<rule>"
    And "/web" answers 200 with "hi"
    And "/missing" answers 404 with "app.unknown"

    Examples:
      | act                 | app     | verb     | status | rule           |
      | deploy of no module | web     | deploy   | 400    | module.invalid |
      | deploy of no module | missing | deploy   | 400    | module.invalid |
      | rollback            | missing | rollback | 404    | app.unknown    |
