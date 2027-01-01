@appointment_reminders
Feature: Appointment reminders
  Patients with a booked visit inside the site's lead window receive one text reminder
  carrying only the clinic name, date, time and clinic phone.

  Background:
    Given reminder site "EXAMPLE CLINIC" has lead time 24 hours
    And synthetic patient "RIVER,MORGAN" is booked at 2027-02-03 09:00
    And the test preference source gives that patient the fake text channel

  Scenario: Running the job twice inside the window sends one reminder only
    Given the site clock reads 2027-02-02 10:00
    When the appointment reminder job runs twice for site "EXAMPLE CLINIC"
    Then exactly one reminder delivery was recorded
    And the reminder message names the clinic, date, time, and clinic phone only

  Scenario: A cancelled appointment sends no reminder
    Given the site clock reads 2027-02-02 10:00
    And the booked appointment is cancelled
    When the appointment reminder job runs for site "EXAMPLE CLINIC"
    Then no reminder deliveries were recorded
    And no reminder delivery log rows exist

  Scenario: A site without lead time sends nothing
    Given reminder site "EXAMPLE OTHER CLINIC" has no lead time configured
    And the site clock reads 2027-02-02 10:00
    When the appointment reminder job runs for site "EXAMPLE OTHER CLINIC"
    Then no reminder deliveries were recorded
    And no reminder delivery log rows exist

  Scenario: A scheduling gateway error sends nothing and logs without patient data
    Given the site clock reads 2027-02-02 10:00
    And scheduling appointments for site "EXAMPLE CLINIC" raise an RPC error mentioning patient "RIVER,MORGAN"
    When the appointment reminder job runs for site "EXAMPLE CLINIC"
    Then no reminder deliveries were recorded
    And no reminder delivery log rows exist
    And the reminder error log names site "EXAMPLE CLINIC" and the RPC error class
    And the reminder error log does not contain "RIVER,MORGAN"