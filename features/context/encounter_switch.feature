# frozen_string_literal: true

@app
Feature: Encounter context switching via ContextBroker
  Opening or changing the active encounter is published to subscribers and guards writes.

  Scenario: Opening an encounter is published to subscribers
    Given a clinician session "sess-synthetic-a"
    And a panel "vitals-panel" subscribed to context changes for that session
    And patient "100001" is active in that session
    When the clinician opens encounter "5001" in that session
    Then the panel "vitals-panel" should have received a context change of type "encounter" with encounter "5001"

  Scenario: A write against a previous encounter after a switch is rejected and audited
    Given a clinician session "sess-synthetic-a"
    And patient "100001" with encounter "5001" is active in that session
    When the clinician opens encounter "5002" in that session
    And a write is attempted for patient "100001" and encounter "5001" in that session
    Then the write should be rejected as a context mismatch
    And a security audit event should record the rejected write for patient "100001"

  Scenario: A write for the current patient and encounter is accepted
    Given a clinician session "sess-synthetic-a"
    And patient "100001" with encounter "5001" is active in that session
    When a write is attempted for patient "100001" and encounter "5001" in that session
    Then the write should be authorized