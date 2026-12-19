# frozen_string_literal: true

@app
Feature: Patient context switching via ContextBroker
  When the clinician selects a different patient, subscribed panels hydrate in parallel
  from the broker and stale writes must be rejected.

  Scenario: A subscribed panel sees the patient switch
    Given a clinician session "sess-synthetic-a"
    And a panel "chart-summary" subscribed to context changes for that session
    When the clinician selects patient "100001" in that session
    Then the panel "chart-summary" should have received a context change of type "patient" with patient "100001"

  Scenario: Switching patient clears the encounter and subscribers see the change
    Given a clinician session "sess-synthetic-a"
    And a panel "encounter-banner" subscribed to context changes for that session
    And patient "100001" with encounter "5001" is active in that session
    When the clinician selects patient "100002" in that session
    Then the panel "encounter-banner" should have received a patient context change clearing the encounter
    And the current context for that session should have patient "100002" and no encounter

  Scenario: A write against the previous patient after a switch is rejected and audited
    Given a clinician session "sess-synthetic-a"
    And patient "100001" is active in that session
    When the clinician selects patient "100002" in that session
    And a write is attempted for patient "100001" without an encounter in that session
    Then the write should be rejected as a context mismatch
    And a security audit event should record the rejected write for patient "100001"