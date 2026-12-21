@health_summary
Feature: Health summary in the chart
  As a provider at a patient's visit
  I want the patient's RPMS health summary by type
  So that I have the quick view of the patient staff rely on

  # lakeraven-ehr#1339. Read only, over RpmsRpc::HealthSummary (summary_types,
  # for_patient). Runs on the stand-in: the summary types and the summary are
  # answered in the broker client's own shapes. "DEMO,ALICE" is a synthetic
  # name the steps map to a demo-site patient.

  Background:
    Given the site defines the health summary types "ADULT REGULAR" and "PEDIATRIC"
    And the patient "DEMO,ALICE" has an "ADULT REGULAR" summary with sections "DEMOGRAPHICS" and "IMMUNIZATIONS"

  Scenario: The default summary is shown in sections
    When a provider opens the health summary
    Then the "ADULT REGULAR" summary is shown
    And it has the sections "DEMOGRAPHICS" and "IMMUNIZATIONS"

  Scenario: Another summary type can be chosen
    When a provider chooses the "PEDIATRIC" summary type
    Then the "PEDIATRIC" summary is requested for the patient

  Scenario: An unknown summary type is refused
    When a provider asks for the summary type "NOT A TYPE"
    Then the view says that summary type is not defined at this site
    And no summary is requested

  Scenario: Fail closed when the summary cannot be read
    Given the RPMS health summary call fails
    When a provider opens the health summary
    Then the view says the health summary could not be read
    And no partial summary is shown as complete

  Scenario: Opening a summary is audited
    When a provider opens the health summary
    Then the health summary access is recorded against the patient and the provider
