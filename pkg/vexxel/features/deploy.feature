Feature: Deploying apps with the vexxel command

  @ID-CLI-DEPLOY-01 @smoke
  Scenario: A folder is deployed and answers
    Given the folder of "hello" answers "one"
    When vexxel is run with "deploy @hello"
    Then it exits 0
    And it says "deployed hello "
    And the app "hello" answers "one"

  @ID-CLI-DEPLOY-02 @smoke
  Scenario: A second version is listed and rolled back
    Given the folder of "hello" answers "one"
    And vexxel is run with "deploy @hello"
    And the folder of "hello" answers "two"
    When vexxel is run with "deploy @hello"
    Then it says "(previous "
    And the app "hello" answers "two"
    When vexxel is run with "list"
    Then it exits 0
    And it says ", before: "
    When vexxel is run with "rollback hello"
    Then it exits 0
    And it says "rolled back hello "
    And the app "hello" answers "one"

  @ID-CLI-DEPLOY-03 @smoke
  Scenario: An agent reads the three commands as JSON
    Given the folder of "hello" answers "one"
    When vexxel is run with "deploy @hello --json"
    Then it exits 0
    And it says '"schema":1,"ok":true,"app":"hello","id":"'
    Given the folder of "hello" answers "two"
    When vexxel is run with "deploy @hello --json"
    And vexxel is run with "list --json"
    Then it says '"schema":1,"ok":true,"apps":[{"app":"hello","current":"'
    And it says '"history":["'
    When vexxel is run with "rollback hello --json"
    Then it exits 0
    And it says '"schema":1,"ok":true,"app":"hello","id":"'
    And it says '"previous":"'

  @ID-CLI-DEPLOY-04
  Scenario: A name other than the package's
    Given the folder of "hello" answers "one"
    When vexxel is run with "deploy @hello --app=greeting"
    Then it exits 0
    And it says "deployed greeting "
    And the app "greeting" answers "one"

  @ID-CLI-DEPLOY-05
  Scenario: A first deployment cannot be rolled back
    Given the folder of "hello" answers "one"
    And vexxel is run with "deploy @hello"
    When vexxel is run with "rollback hello --json"
    Then it exits 1
    And it says '"rule":"rollback.nothing"'
    And the app "hello" answers "one"

  @ID-CLI-DEPLOY-06
  Scenario: A build that fails deploys nothing
    Given the folder of "hello" does not build
    When vexxel is run with "deploy @hello --json"
    Then it exits 1
    And it says '"rule":"build.failed"'
    When vexxel is run with "list"
    Then it says "nothing is deployed"

  @ID-CLI-DEPLOY-08 @smoke
  Scenario: Without the shared key nothing is deployed
    Given the folder of "hello" answers "one"
    And the file "wrong" holds "nope"
    When vexxel is run with "deploy @hello --key-file @wrong --json"
    Then it exits 1
    And it says '"rule":"key.refused"'
    When vexxel is run with "list"
    Then it says "nothing is deployed"

  @ID-CLI-DEPLOY-07
  Scenario Outline: A command that cannot be done says why
    When vexxel is run with "<arguments>"
    Then it exits <status>
    And it says "<line>"

    Examples:
      | arguments                             | status | line                        |
      | rollback ghost --json                 | 1      | app.unknown                 |
      | list --server https://127.0.0.1:1     | 75     | cannot reach                |
      | list --server http://127.0.0.1:1      | 80     | is not HTTPS                |
      | list --key-file /nowhere --json       | 80     | key.unreadable              |
      | deploy /nowhere --json                | 80     | folder.invalid              |
      | rollback Bad_Name --json              | 80     | app.name-invalid            |
      | deploy --json                         | 80     | args.missing                |
      | list --bogus                          | 80     | unknown flag: --bogus       |
      | list --server                         | 80     | --server needs a value      |
      | frobnicate --json                     | 81     | command.unknown             |
      | --help                                | 0      | usage: vexxel deploy FOLDER |
      | --version                             | 0      | vexxel 0.1.0                |
