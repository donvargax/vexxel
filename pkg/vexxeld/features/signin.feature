Feature: The control door and the dashboard answer only to the shared key, over HTTPS

  @ID-SIGNIN-01 @smoke
  Scenario: Without the key, or with a wrong one, the control door gives nothing
    Given a running server
    And "hello" is deployed to "web"
    Then without a key the control door answers 401
    And with a wrong key the control door answers 401
    And with the key the control door answers 200
    And "/web" answers 200 with "hi"
    And the apps' door serves no control page

  @ID-SIGNIN-02 @smoke
  Scenario: A browser signs in, and its cookie only opens reading pages
    Given a running server
    And "hello" is deployed to "web"
    Then signing in with a wrong key is refused
    When the browser signs in with the key
    Then the browser's cookie is kept from scripts, plain HTTP and other sites
    And the browser reads the dashboard
    And the browser's cookie cannot deploy, roll back or list

  @ID-SIGNIN-03
  Scenario: Replacing the key cuts off the old key and the open browser session
    Given a running server
    And "hello" is deployed to "web"
    And the browser signs in with the key
    When the key is replaced
    Then the old key is refused
    And the browser's session is refused
    And with the key the control door answers 200
    And "/web" answers 200 with "hi"

  @ID-SIGNIN-04 @only-binary
  Scenario: Plain HTTP to the control door gets nothing
    Given a running server
    Then plain HTTP to the control door gets no answer

  @ID-SIGNIN-05 @only-binary
  Scenario: The server makes its certificate once and prints its fingerprint
    Given a running server
    Then it has printed the fingerprint of the certificate it made
    When the server is restarted
    Then it has printed the same fingerprint again
    And with the key the control door answers 200

  @ID-SIGNIN-06 @only-binary
  Scenario: The operator's certificate is served in place of a made one
    Given a running server with the operator's certificate
    Then it has printed the fingerprint of the operator's certificate
    And it has made no certificate
    And with the key the control door answers 200
