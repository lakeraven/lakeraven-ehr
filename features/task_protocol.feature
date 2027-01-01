# frozen_string_literal: true

Feature: Guided task protocol with step verification
  As a pharmacy technician
  I need ordered verification steps for sterile preparation tasks
  So that each critical action is confirmed before the task advances

  Scenario: IV admixture happy path completes all steps
    Given a task protocol service with default seeded definitions
    And an IV admixture order with synthetic NDCs and drug volume 10 mL
    When I start the IV admixture protocol
    And I complete each protocol step by answering with the correct verification data
    Then the protocol run should be complete
    And the run should have no hold reason

  Scenario: Lyophilized reconstitution happy path completes through diluent volume
    Given a task protocol service with default seeded definitions
    And a lyophilized reconstitution order with synthetic NDCs and diluent volume 5 mL
    When I start the lyophilized reconstitution protocol
    And I complete each protocol step by answering with the correct verification data
    Then the protocol run should be complete

  Scenario: Wrong drug NDC scan holds the task
    Given a task protocol service with default seeded definitions
    And an IV admixture order with synthetic NDCs and drug volume 10 mL
    When I start the IV admixture protocol
    And I confirm hand hygiene
    And I scan barcode "00000-9999-99" for the current step
    Then the protocol submission should fail with verification error :barcode_mismatch
    And the protocol run should be held with reason :barcode_mismatch

  Scenario: Out-of-tolerance drawn volume holds the task
    Given a task protocol service with default seeded definitions
    And an IV admixture order with synthetic NDCs and drug volume 10 mL
    When I start the IV admixture protocol
    And I confirm hand hygiene
    And I scan the ordered drug NDC for the current step
    And I enter numeric volume "10.501" mL for the current step
    Then the protocol submission should fail with verification error :out_of_tolerance
    And the protocol run should be held with reason :out_of_tolerance
