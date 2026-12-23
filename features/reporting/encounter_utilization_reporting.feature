Feature: Encounter and utilization reporting
  As a program manager
  I need encounter volume, unique-patient counts and a few program metrics for a date range
  So that I can review utilization without exporting to spreadsheets

  # Service layer only (#335, first slice). Encounters are synthetic and are
  # handed to the report directly; the report is read-only and has no default
  # RPMS reader. Only finished encounters with a recognised class are counted;
  # a facility report counts only its own locations and names finished visits
  # that have no location. A status, date or location the report cannot read
  # fails the report rather than being guessed at or dropped.

  Background:
    Given synthetic encounters for 3 patients across Q1 and Q2 with classes "AMB" and "HH":
      | patient | class | date       | status   | location |
      | 900001  | AMB   | 2026-02-10 | finished | 4001     |
      | 900001  | AMB   | 2026-05-03 | finished | 4001     |
      | 900002  | AMB   | 2026-03-01 | finished | 4001     |
      | 900002  | HH    | 2026-04-15 | finished | 4001     |
      | 900003  | AMB   | 2026-01-20 | finished | 4001     |
      | 900003  | HH    | 2026-06-30 | finished | 4001     |
    And the encounter reporting period is "2026-01-01" to "2026-06-30"
    And the reporting facility locations are "4001"

  Scenario: Quarterly encounter summary grouped by quarter and class
    When I run the encounter report with "facility" scope
    Then the quarterly encounter summary should be:
      | quarter | class_code | encounters | unique_patients |
      | 2026-Q1 | AMB        | 3          | 3               |
      | 2026-Q2 | AMB        | 1          | 1               |
      | 2026-Q2 | HH         | 2          | 2               |

  Scenario: Utilization summary shows total encounters and unique patients
    When I run the encounter report with "facility" scope
    Then the utilization summary should show 6 total encounters
    And the utilization summary should show 3 unique patients
    And the utilization summary by class should be:
      | class_code | encounters | unique_patients |
      | AMB        | 4          | 3               |
      | HH         | 2          | 2               |

  Scenario Outline: Metrics carry their scope
    When I run the encounter report with "<scope>" scope
    Then the program metrics should include "active_panel" with value 3
    And the program metrics should include encounter volume for class "AMB" with value 4
    And the program metrics should include encounter volume for class "HH" with value 2
    And every program metric should be labelled with scope "<scope>"
    And the quarterly encounter summary should be labelled with scope "<scope>"
    And the utilization summary should be labelled with scope "<scope>"

    Examples:
      | scope    |
      | facility |
      | system   |

  Scenario: Missing breakdowns are named, not zeroed
    When I run the encounter report with "facility" scope
    Then the quarterly encounter summary should name demographic bands as "not available"
    And the utilization summary should name demographic bands as "not available"
    And the program metrics should include "demographic_bands" with text "not available"
    And no demographic band should be reported as zero or blank
    And the CSV export should name demographic bands as "not available"

  Scenario: Encounters that are not utilization are left out of the counts
    Given these further synthetic encounters:
      | patient | class | date       | status    | location |
      | 900001  | AMB   | 2026-02-11 | cancelled | 4001     |
      | 900002  | AMB   | 2026-03-02 | planned   | 4001     |
      | 900003  | AMB   | 2026-01-21 | finished  | 4002     |
      | 900001  | amb   | 2026-02-12 | finished  | 4001     |
      | 900002  |       | 2026-04-16 | finished  | 4001     |
      | 900003  | HH    |            | finished  | 4001     |
    When I run the encounter report with "facility" scope
    Then the utilization summary should show 6 total encounters
    And the utilization summary should show 3 unique patients
    And the utilization summary by class should be:
      | class_code | encounters | unique_patients |
      | AMB        | 4          | 3               |
      | HH         | 2          | 2               |
    And the quarterly encounter summary should be:
      | quarter | class_code | encounters | unique_patients |
      | 2026-Q1 | AMB        | 3          | 3               |
      | 2026-Q2 | AMB        | 1          | 1               |
      | 2026-Q2 | HH         | 2          | 2               |
    And the report should show 1 undated encounters and 2 unclassified encounters
    And the program metrics should include "undated_encounters" with value 1
    And the program metrics should include "unclassified_encounters" with value 2
    And the CSV export should show 1 undated encounters and 2 unclassified encounters
    And the report should show 0 unlocated encounters
    And the last CSV row should show 0 unlocated encounters

  Scenario: A facility report names finished visits that have no location
    Given these further synthetic encounters:
      | patient | class | date       | status    | location |
      | 900001  | AMB   | 2026-02-12 | finished  |          |
      | 900002  | HH    |            | finished  |          |
      | 900003  |       | 2026-04-16 | finished  |          |
      | 900003  | AMB   | 2026-01-22 | cancelled |          |
      | 900001  | AMB   | 2025-12-31 | finished  |          |
    When I run the encounter report with "facility" scope
    Then the utilization summary should show 6 total encounters
    And the utilization summary should show 3 unique patients
    And the utilization summary by class should be:
      | class_code | encounters | unique_patients |
      | AMB        | 4          | 3               |
      | HH         | 2          | 2               |
    And the report should show 3 unlocated encounters
    And the report should show 0 undated encounters and 0 unclassified encounters
    And the program metrics should include "unlocated_encounters" with value 3
    And the last CSV row should show 3 unlocated encounters

  Scenario: A system report counts visits with no location and names none as unlocated
    Given these further synthetic encounters:
      | patient | class | date       | status   | location |
      | 900001  | AMB   | 2026-02-12 | finished |          |
      | 900002  | HH    |            | finished |          |
      | 900003  |       | 2026-04-16 | finished |          |
    When I run the encounter report with "system" scope
    Then the utilization summary should show 7 total encounters
    And the utilization summary should show 3 unique patients
    And the report should show 0 unlocated encounters
    And the report should show 1 undated encounters and 1 unclassified encounters
    And the program metrics should include "unlocated_encounters" with value 0
    And the last CSV row should show 0 unlocated encounters

  Scenario Outline: An encounter whose status cannot be read fails the report
    Given these further synthetic encounters:
      | patient | class | date       | status   | location |
      | 900002  | AMB   | 2026-03-02 | <status> | 4002     |
    When I run the encounter report with "<scope>" scope
    Then every encounter summary should fail because the encounter source is unreadable
    And no encounter totals should be shown

    Examples:
      | scope    | status   |
      | facility | FINISHED |
      | facility |          |
      | system   | Finished |
      | system   | done     |

  Scenario: A system report counts every location
    Given these further synthetic encounters:
      | patient | class | date       | status   | location |
      | 900003  | AMB   | 2026-01-21 | finished | 4002     |
    When I run the encounter report with "system" scope
    Then the utilization summary should show 7 total encounters
    And the utilization summary should show 3 unique patients
    And the utilization summary should be labelled with scope "system"

  Scenario: A failed encounter read fails the report
    Given the encounter read fails for patient "900002"
    When I run the encounter report with "facility" scope
    Then every encounter summary should fail with the read failure
    And no encounter totals should be shown

  Scenario: CSV totals match on-screen totals
    When I run the encounter report with "facility" scope
    And I export the utilization summary as CSV
    Then the CSV header should be "scope,period_start,period_end,class_code,encounters,unique_patients"
    And the CSV "TOTAL" row should match the utilization summary totals
    And each CSV class row should match the utilization summary by class
    And the CSV export should not contain any patient identifier
    And the encounter report should not show any patient identifier when inspected
    And the encounter report should not show any patient identifier when serialised
