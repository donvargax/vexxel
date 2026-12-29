Feature: Each app has its own data, and a change of its shape loses none of it

  @ID-DATA-01 @smoke
  Scenario: Two apps read and write only their own data
    Given a running server
    When "notes1" is deployed to "alpha"
    And "notes1" is deployed to "beta"
    Then "/alpha/add/apricot" answers 200 with '"changes":1'
    And "/beta/add/kiwi" answers 200 with '"changes":1'
    And "/alpha/list" answers 200 with '"rows":[["apricot"]]'
    And "/beta/list" answers 200 with '"rows":[["kiwi"]]'

  @ID-DATA-02 @only-binary
  Scenario: Data survives a restart
    Given a running server
    When "notes1" is deployed to "alpha"
    And "notes1" is deployed to "beta"
    And "/alpha/add/apricot" answers 200 with '"changes":1'
    And "/beta/add/kiwi" answers 200 with '"changes":1'
    And the server is restarted
    Then "/alpha/list" answers 200 with '"rows":[["apricot"]]'
    And "/beta/list" answers 200 with '"rows":[["kiwi"]]'

  @ID-DATA-03 @smoke
  Scenario: A deploy that adds a table and a column copies the file first and keeps the rows
    Given a running server
    When "notes1" is deployed to "web"
    And "/web/add/apricot" answers 200 with '"changes":1'
    And "notes2" is deployed to "web"
    Then "/web/list" answers 200 with '"rows":[["apricot"]]'
    And the reply warns of nothing
    And the copy taken holds "apricot" for "SELECT body FROM notes"
    And the copy taken holds "0,id,INTEGER,0,,1;1,body,TEXT,1,'',0" for "PRAGMA table_info(notes)"
    And the data of "web" holds "apricot,0" for "SELECT body, pinned FROM notes"

  @ID-DATA-04 @smoke
  Scenario: A rollback moves the code and leaves the data, and the earlier code still works
    Given a running server
    When "notes1" is deployed to "web"
    And "/web/add/apricot" answers 200 with '"changes":1'
    And "notes2" is deployed to "web"
    And "/web/add/pear" answers 200 with '"changes":1'
    And "web" is rolled back
    Then the reply warns of nothing
    And "/web/add/fig" answers 200 with '"changes":1'
    And "/web/list" answers 200 with '"rows":[["apricot"],["pear"],["fig"]]'

  @ID-DATA-05 @smoke
  Scenario: A rollback to code that cannot read the data happens, and is told, recorded and offered a copy
    Given a running server
    When "notes1" is deployed to "web"
    And "/web/add/apricot" answers 200 with '"changes":1'
    And "notes3" is deployed to "web"
    And "/web/add/pear" answers 200 with '"changes":1'
    And "web" is rolled back
    Then the reply warns of "it wants notes.body"
    And the reply warns of "does not hold all current values"
    And the audit log of "web" says "it wants notes.body"
    And the copy offered holds "apricot" for "SELECT body FROM notes"
    And "web" has 1 deployments and serves its latest
    And the data of "web" holds "apricot;pear" for "SELECT text FROM notes"

  @ID-DATA-06
  Scenario: Older code promoted again after a rename, and rolled back from, is told both times
    Given a running server
    When "notes1" is deployed to "web"
    And "/web/add/apricot" answers 200 with '"changes":1'
    And "notes3" is deployed to "web"
    And "/web/add/pear" answers 200 with '"changes":1'
    And "notes1" is deployed to "web"
    Then the reply warns of "it does not show the values in notes.text"
    And the reply warns of "does not hold all current values"
    And the copy taken holds "apricot;pear" for "SELECT text FROM notes"
    And the copy offered holds "apricot" for "SELECT body FROM notes"
    When "/web/add/fig" answers 200 with '"changes":1'
    And "web" is rolled back
    Then the reply warns of "it does not show the values in notes.body"
    And the reply warns of "does not hold all current values"
    And the audit log of "web" says "it does not show the values in notes.body"
    And the copy offered holds "apricot;pear" for "SELECT text FROM notes"
    And "/web/list" answers 200 with '"rows":[["apricot"],["pear"],[""]]'

  @ID-DATA-07
  Scenario: A shape the database cannot take deploys nothing
    Given the app "web" may keep 2 deployments
    And a running server
    When "notes1" is deployed to "web"
    And "/web/add/apricot" answers 200 with '"changes":1'
    Then a deploy of "notesbad" to "web" is refused with 409 "schema.failed"
    And "web" has 1 deployments and serves its latest
    And "/web/list" answers 200 with '"rows":[["apricot"]]'
    When "notes2" is deployed to "web"
    Then "web" has 2 deployments and serves its latest
    And a deploy of "notes3" to "web" is refused with 409 "deploy.limit"
