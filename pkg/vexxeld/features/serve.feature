Feature: Apps served side by side, deployed and rolled back

  @ID-SERVE-01 @smoke
  Scenario: Two apps in one server are told apart
    Given a running server
    When "hello" is deployed to "alpha"
    And "hog" is deployed to "beta"
    Then "/alpha/ana" answers 200 with "hi ana"
    And "/beta" answers 200 with "hog here"
    And "/gamma" answers 404 with "app.unknown"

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
