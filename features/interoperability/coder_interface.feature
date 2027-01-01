@coder_interface
Feature: RPMS coder interface on visits from the engine
  # The pinned RPMS twin has APCD3M routines and message defs but no GIS
  # transaction type or 3M sender process; @live scenarios 1 and 2 report
  # "could not determine" until those FileMan entries exist.

  @live
  Scenario: Outbound message for an engine-written visit
    Given a synthetic patient and a visit with two diagnoses written through the engine
    When the coder interface builds its outbound message for that visit (OUT^APCD3M)
    Then the message has PID, PV1 with the visit IEN, and one DG1 per diagnosis with its provider narrative

  @live
  Scenario: Returned codes file against the engine-written visit
    Given a returned message with DG1 and PR1 segments for that visit
    When it is processed (IN^APCD3M) and filed
    Then the visit's V POV entries carry the returned ICD-10-CM codes

  @mock_only
  Scenario: Fail closed when the interface is absent
    Given a build without the GIS transaction for the coder interface
    When the test runs
    Then it reports "could not determine" and does not pass
