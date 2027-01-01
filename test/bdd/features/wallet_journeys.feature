Feature: Wallet journeys on the real app controllers
  As someone who keeps my money records on my phone
  I want offline mode, Google upgrades and sign-out to keep every entry safe
  So that no connection problem or interruption costs me data

  Scenario: An offline wallet survives reopening the app and never contacts the cloud
    Given my phone has an offline wallet with entries "rent 120000, food 1250"
    When I close and reopen the app
    Then my phone shows the entries "rent 120000, food 1250"
    And the cloud was never contacted

  Scenario: Connecting an unused Google account moves the whole offline wallet
    Given my phone has an offline wallet with entries "rent 120000, food 1250"
    When I connect the Google account "ana"
    Then the upgrade completes
    And my phone shows the entries "rent 120000, food 1250"
    And the cloud wallet of "ana" holds the entries "rent 120000, food 1250"
    And another phone signed in as "ana" shows the entries "rent 120000, food 1250"

  Scenario: Keeping both wallets loses nothing from either side
    Given the Google account "ana" already has a cloud wallet with entries "salary 250000"
    And my phone has an offline wallet with entries "rent 120000, food 1250"
    When I connect the Google account "ana"
    Then I am asked which wallet to keep, with 2 entries here and 1 in the cloud
    And the cloud wallet of "ana" holds the entries "salary 250000"
    When I choose to keep "both wallets"
    Then the upgrade completes
    And my phone shows the entries "salary 250000, rent 120000, food 1250"
    And the cloud wallet of "ana" holds the entries "salary 250000, rent 120000, food 1250"

  Scenario: Keeping this phone's wallet replaces the cloud wallet
    Given the Google account "ana" already has a cloud wallet with entries "salary 250000"
    And my phone has an offline wallet with entries "rent 120000"
    When I connect the Google account "ana"
    And I choose to keep "this phone"
    Then the upgrade completes
    And my phone shows the entries "rent 120000"
    And the cloud wallet of "ana" holds the entries "rent 120000"

  Scenario: Keeping the cloud wallet leaves the cloud untouched
    Given the Google account "ana" already has a cloud wallet with entries "salary 250000"
    And my phone has an offline wallet with entries "rent 120000"
    When I connect the Google account "ana"
    And I choose to keep "the cloud wallet"
    Then the upgrade completes
    And my phone shows the entries "salary 250000"
    And the cloud wallet of "ana" holds the entries "salary 250000"

  Scenario: Cancelling the choice keeps the offline wallet and the cloud wallet
    Given the Google account "ana" already has a cloud wallet with entries "salary 250000"
    And my phone has an offline wallet with entries "rent 120000"
    When I connect the Google account "ana"
    And I cancel the upgrade
    Then the Google session is closed
    When I close and reopen the app
    Then my phone is still in offline mode
    And my phone shows the entries "rent 120000"
    And the cloud wallet of "ana" holds the entries "salary 250000"

  Scenario: Closing the app at the choice leaves everything as it was
    Given the Google account "ana" already has a cloud wallet with entries "salary 250000"
    And my phone has an offline wallet with entries "rent 120000"
    When I connect the Google account "ana"
    And I close and reopen the app
    Then my phone is still in offline mode
    And my phone shows the entries "rent 120000"
    And the cloud wallet of "ana" holds the entries "salary 250000"

  Scenario: Losing the connection while connecting Google changes nothing
    Given my phone has an offline wallet with entries "rent 120000"
    And the connection is down
    When I connect the Google account "ana"
    Then I am told "Nothing was changed"
    And my phone is still in offline mode
    And my phone shows the entries "rent 120000"
    When the connection returns
    And I connect the Google account "ana"
    Then the upgrade completes
    And the cloud wallet of "ana" holds the entries "rent 120000"

  Scenario: Closing the app before the first upload still delivers the wallet later
    Given my phone has an offline wallet with entries "rent 120000, food 1250"
    And uploads are failing
    When I connect the Google account "ana"
    Then the upgrade completes
    And "ana" has no cloud wallet
    And my phone still has changes to upload
    When the connection returns
    And I close and reopen the app
    Then the cloud wallet of "ana" holds the entries "rent 120000, food 1250"
    And my phone shows the entries "rent 120000, food 1250"

  Scenario: Signing out clears the phone and signing in brings the wallet back
    Given my phone is signed in as "ana" with entries "salary 250000, food 1250"
    When I sign out
    Then my phone shows no entries
    When I close and reopen the app
    Then my phone shows no entries
    When I sign in as "ana"
    Then my phone shows the entries "salary 250000, food 1250"

  Scenario: Signing out without a connection never shows my wallet to the next person
    Given my phone is signed in as "ana" with entries "salary 250000"
    And the connection is down
    When I sign out
    And the connection returns
    And I sign in as "ben"
    Then my phone shows no entries
    And "ben" has no cloud wallet
    And the cloud wallet of "ana" holds the entries "salary 250000"
