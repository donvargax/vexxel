Feature: Trusting a server's hostnames with the vexxel command

  @ID-CLI-TRUST-01 @smoke @linux @certutil
  Scenario: One command trusts the server and says how to undo it
    When vexxel is run with "trust"
    Then it exits 0
    And it says "added "
    And it says "to undo: "
    And it says ".localhost"
    And the browser store trusts 1 authority

  @ID-CLI-TRUST-02 @smoke @linux @certutil
  Scenario: Trusting again changes nothing
    When vexxel is run with "trust"
    And vexxel is run with "trust"
    Then it exits 0
    And it says "already there: "
    And it says "to undo: "
    And the browser store trusts 1 authority

  @ID-CLI-TRUST-03 @smoke
  Scenario: Deploying trusts nothing
    Given the folder of "hello" answers "one"
    When vexxel is run with "deploy @hello"
    Then it exits 0
    And it says "https://hello.localhost"
    And the browser store trusts 0 authorities

  @ID-CLI-TRUST-04 @linux @certutil
  Scenario: A script reads what was trusted as JSON
    When vexxel is run with "trust --json"
    Then it exits 0
    And it says '"schema":1,"ok":true,"sha256":"'
    And it says '"undo":'

  @ID-CLI-TRUST-05 @smoke @only-in-process
  Scenario: A server without an authority for hostnames leaves the store alone
    Given the server has no authority for hostnames
    When vexxel is run with "trust --json"
    Then it exits 1
    And it says '"rule":"trust.nothing"'
    And the browser store trusts 0 authorities

  @ID-CLI-TRUST-06
  Scenario Outline: A trust command that cannot be done says why
    When vexxel is run with "<arguments>"
    Then it exits <status>
    And it says "<line>"
    And the browser store trusts 0 authorities

    Examples:
      | arguments                          | status | line                      |
      | trust me                           | 80     | unexpected argument: me   |
      | trust --app web                    | 80     | trust takes no --app      |
      | trust --server https://127.0.0.1:1 | 75     | cannot reach              |
      | trust --server http://127.0.0.1:1  | 80     | is not HTTPS              |

  @ID-CLI-TRUST-07 @only-binary @linux @certutil
  Scenario: Trusting touches no file of the person's
    Given the home folder has ".vexxel-authority.pem" and ".vexxel-trust-0" that say "mine"
    When vexxel is run with "trust"
    Then it exits 0
    And the browser store trusts 1 authority
    And the home folder has those files and nothing new but the store
    When vexxel is run with "trust"
    Then it exits 0
    And it says "to undo: "
    And the home folder has those files and nothing new but the store

  @ID-CLI-TRUST-08 @only-binary @linux @certutil
  Scenario: A store that cannot be used leaves the person's files alone too
    Given the home folder has ".vexxel-authority.pem" and ".vexxel-trust-0" that say "mine"
    And the browser store is broken
    When vexxel is run with "trust --json"
    Then it exits 1
    And it says '"rule":"trust.failed"'
    And the home folder has those files and nothing new but the store
