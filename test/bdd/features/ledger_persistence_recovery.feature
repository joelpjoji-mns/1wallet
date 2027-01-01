Feature: Recover from a rejected local wallet save

  Scenario: The preferences store returns false while saving an offline expense
    Given an offline wallet with a durably stored balance of 1000 minor units
    When saving a 250 minor-unit expense is refused by the preferences store
    Then the save reports a failure and the previous wallet survives restart
    When I retry the same expense with storage available
    Then the restarted wallet has one expense and a balance of 750 minor units

  Scenario: The preferences store throws while saving an offline expense
    Given an offline wallet with a durably stored balance of 1000 minor units
    When saving a 250 minor-unit expense is interrupted by a preferences write error
    Then the save reports a failure and the previous wallet survives restart
    When I retry the same expense with storage available
    Then the restarted wallet has one expense and a balance of 750 minor units
