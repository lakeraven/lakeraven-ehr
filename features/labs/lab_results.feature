@lab_results
Feature: Lab results in the chart
  As a provider at a patient's visit
  I want the patient's released lab results from RPMS in the chart
  So that I read the values, units, reference ranges and flags RPMS released

  # lakeraven-ehr#1337. Read-only: RpmsRpc::Lab.results, released specimens
  # only. Runs on the stand-in, with "today" pinned to 2026-12-01 so the last
  # 90 days hold all three specimens below.

  Background:
    Given the patient "DEMO,ALICE" has these lab specimens in RPMS
      | collected   | test      | value | units | reference | flag | released    |
      | 2026-11-02  | GLUCOSE   | 182   | mg/dL | 70-110    | H    | 2026-11-02  |
      | 2026-10-01  | POTASSIUM | 4.1   | mmol/L| 3.5-5.1   |      | 2026-10-01  |
      | 2026-11-20  | A1C       |       |       |           |      |             |

  Scenario: Released results are listed newest first
    When a provider opens lab results for the last 90 days
    Then the GLUCOSE specimen of 2026-11-02 is listed before the POTASSIUM specimen of 2026-10-01
    And each row shows value, units and reference range

  Scenario: Abnormal results are flagged
    When a provider opens lab results for the last 90 days
    Then the GLUCOSE result is flagged high
    And the POTASSIUM result carries no flag

  Scenario: Unreleased results are not shown
    When a provider opens lab results for the last 90 days
    Then no A1C result is shown

  Scenario: An empty range says so
    When a provider opens lab results for a range with no specimens
    Then the view says no released results were found for that range

  Scenario: Fail closed when results cannot be read
    Given the RPMS lab results call fails
    When a provider opens lab results
    Then the view says lab results could not be read
    And it does not say the patient has no results

  Scenario: Opening results is audited
    When a provider opens lab results
    Then the access is recorded against the patient and the provider
