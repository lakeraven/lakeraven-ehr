@intake_form_authoring
Feature: Site manager intake form authoring
  As a site manager at EXAMPLE CLINIC
  I need to author and version intake questionnaires without a code change
  So that front-desk intake can follow the site's current form

  Scenario: Publishing a new version supersedes the previous active version
    Given the signed-on site is EXAMPLE CLINIC
    And a site manager is signed in
    And an active intake form "Nutrition intake" version 1 exists for this site
    When the site manager authors a new draft version from that form
    And the site manager publishes the new draft
    Then intake form "Nutrition intake" version 2 is active
    And intake form "Nutrition intake" version 1 is retired and still readable
    And intake form "Nutrition intake" version 2 includes question "weight"
    And intake form "Nutrition intake" version 1 does not include question "weight"

  Scenario: A published version is never edited
    Given the signed-on site is EXAMPLE CLINIC
    And a site manager is signed in
    And a published intake form "Nutrition intake" version 1 exists for this site
    When the site manager attempts to change the published questionnaire
    Then the change is refused and version 1 is unchanged

  Scenario: Only a site manager can publish an intake form
    Given the signed-on site is EXAMPLE CLINIC
    And a draft intake form "Nutrition intake" exists for this site
    And a front-desk user is signed in
    When the front-desk user attempts to publish the draft
    Then the publish is refused with forbidden
    And the draft remains unpublished

  Scenario: An attachment item is refused on publish naming that item
    Given the signed-on site is EXAMPLE CLINIC
    And a site manager is signed in
    And a draft intake form "Nutrition intake" exists with an attachment item "patient-photo"
    When the site manager attempts to publish that draft
    Then the publish is refused naming linkId "patient-photo"
    And nothing is published