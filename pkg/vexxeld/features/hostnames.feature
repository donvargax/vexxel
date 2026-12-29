Feature: Each app has the root of its own hostname over HTTPS

  @ID-HOST-01 @smoke
  Scenario: An app answers at its hostname and still under its path
    Given a running server
    When "hello" is deployed to "web"
    Then the reply names the hostname of "web"
    And the hostname of "web" answers "/ana" with 200 "hi ana"
    And the hostname of "web" answers "/" with 200 "hi"
    And "/web/ana" answers 200 with "hi ana"

  @ID-HOST-02 @smoke
  Scenario: Two apps answer at their own hostnames and an unknown name is not served
    Given a running server
    When "hello" is deployed to "alpha"
    And "hog" is deployed to "beta"
    Then the hostname of "alpha" answers "/ana" with 200 "hi ana"
    And the hostname of "beta" answers "/" with 200 "hog here"
    And nothing is served at the hostname of "gamma"

  @ID-HOST-03 @smoke @only-in-process
  Scenario: A root-relative call reaches the app at its hostname, even one that begins with its name
    Given a running server
    When a native app that says "one" is deployed to "todo"
    Then "/todo/todos" answers 200 with "one todos"
    And "/todos" answers 404 with "app.unknown"
    And the hostname of "todo" answers "/todos" with 200 "one todos"
    And the hostname of "todo" answers "/todo/x" with 200 "one todo/x"
    And the hostname of "todo" sends back a body of 3000000 bytes

  @ID-HOST-04 @only-binary @linux @native-compiler
  Scenario: A built native app answers root-relative calls at its hostname
    Given a running server
    When a native app that says "one" is deployed to "todo"
    Then "/todo/todos" answers 200 with "one todos"
    And "/todos" answers 404 with "app.unknown"
    And the hostname of "todo" answers "/todos" with 200 "one todos"
    And the hostname of "todo" answers "/todo" with 200 "one todo"
    And the hostname of "todo" sends back a body of 3000000 bytes

  @ID-HOST-05
  Scenario Outline: A name that cannot be a hostname is deployed and served under its path
    Given a running server
    When "hello" is deployed to "<app>"
    Then the reply says "<app>" has no hostname
    And "/<app>/ana" answers 200 with "hi ana"

    Examples:
      | app                                                              |
      | web-                                                             |
      | aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa |

  @ID-HOST-06 @only-binary
  Scenario: A configured domain is served beside localhost
    Given a running server for the domain "apps.test"
    When "hello" is deployed to "web"
    Then "https://web.apps.test/ana" answers over HTTPS with 200 "hi ana"
    And "https://web.localhost/ana" answers over HTTPS with 200 "hi ana"
    And the authority names "localhost, apps.test"

  @ID-HOST-07 @only-binary
  Scenario: A taken HTTPS port moves the hostnames to another one
    Given a running server whose HTTPS port is taken
    When "hello" is deployed to "web"
    Then the hostnames are at another port, which the server printed
    And the hostname of "web" answers "/ana" with 200 "hi ana"
    And "/web/ana" answers 200 with "hi ana"

  @ID-HOST-08 @only-binary
  Scenario: The authority outlives a restart
    Given a running server
    When "hello" is deployed to "web"
    And the server is restarted with the same authority
    Then the hostname of "web" answers "/ana" with 200 "hi ana"

  @ID-HOST-09 @only-binary
  Scenario: A data folder from before hostnames keeps its certificate and gets a separate authority
    Given a running server
    When "hello" is deployed to "web"
    And the server is restarted on the data folder an earlier version left
    Then the control door serves the certificate it had
    And the hostnames have an authority of their own
    And the hostname of "web" answers "/ana" with 200 "hi ana"

  @ID-HOST-10 @only-binary
  Scenario Outline: The hostnames leave the ports of the other doors to them
    Given a running server whose <door> door is at the port HTTPS would take
    When "hello" is deployed to "web"
    Then the <door> door is at that port
    And "/web/ana" answers 200 with "hi ana"
    And the hostnames are at another port, which the server printed
    And the hostname of "web" answers "/ana" with 200 "hi ana"

    Examples:
      | door    |
      | control |
      | public  |

  @ID-HOST-11 @only-binary
  Scenario: A domain taken out of the configuration is taken out of the authority
    Given a running server for the domain "apps.test"
    When "hello" is deployed to "web"
    And the server is restarted without its domain
    Then the authority names "localhost"
    And the server says to trust the new authority and which one to stop trusting
    And the hostname of "web" answers "/ana" with 200 "hi ana"

  @ID-HOST-12 @only-binary
  Scenario: A server whose public port is taken still ends by itself
    When the server is started with a public port that is taken
    Then its process has ended, saying it cannot use that port
