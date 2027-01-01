# frozen_string_literal: true

require "nokogiri"
require_relative "../../test/support/patient_banner_test_helper"

# Steps for features/labs/lab_results.feature (#1337): a patient's released
# lab results in the chart, read through RpmsRpc::Lab.results. On the
# stand-in that read answers the Background's specimens; "today" is pinned so
# "the last 90 days" is the same range on every run.
module LabResultsStepHelpers
  include PatientBannerTestHelper

  # A synthetic patient the demo site does not carry, so the stand-in answers
  # its record here.
  LAB_PATIENTS = {
    "DEMO,ALICE" => { dfn: "990201", name: "DEMO,ALICE", sex: "F", dob: Date.new(1990, 1, 1), ssn: "666990201" }
  }.freeze
  LAB_TODAY = Time.zone.local(2026, 12, 1, 12, 0, 0)
  EMPTY_RANGE = { from: "2025-01-01", to: "2025-03-31" }.freeze

  def lab_doc = Nokogiri::HTML(html_response_body)

  def lab_rows = lab_doc.css("#lab-results [data-test]")

  def lab_row(test_name) = lab_rows.find { |r| r["data-test"] == test_name }

  def lab_blank(cell) = cell.to_s.strip.empty? ? nil : cell.to_s.strip

  # One specimen per table row, in RpmsRpc::Lab.results' shape. A row with no
  # released date is a pending specimen: RPMS has not released it.
  def lab_specimen_from(row, index)
    collected = Date.iso8601(row.fetch("collected").strip)
    released = lab_blank(row["released"])
    { area: "CH", collected_at: Time.zone.local(collected.year, collected.month, collected.day, 8, 0),
      specimen_ien: 500 + index, specimen: "SERUM", accession: "CH #{collected.strftime('%m%d')} #{index + 1}",
      provider: "PROVIDER,TEST",
      tests: [ { test_ien: 900 + index, name: row.fetch("test").strip, value: lab_blank(row["value"]), flag: lab_blank(row["flag"]),
                 units: lab_blank(row["units"]), range: lab_blank(row["reference"]), loinc: nil } ],
      text: released ? [ "Report Released Date/Time: #{Date.iso8601(released).strftime('%m/%d/%Y')}" ] : [],
      released_at: released && Time.zone.parse("#{released} 14:00"), status: released ? :final : :pending }
  end

  def open_lab_patient!
    return if @lab_patient_open

    sign_in_clinician!
    open_patient_context!(@lab_dfn)
    @lab_patient_open = true
  end

  def open_lab_results!(params = {})
    open_lab_patient!
    @lab_range = params
    # Opening the patient context writes its own audit row at the same frozen
    # instant; mark the high-water id so the Then sees only the lab read's rows.
    @lab_audit_floor = Lakeraven::EHR::AuditEvent.maximum(:id) || 0
    get "#{PatientBannerTestHelper::MOUNT}/patients/#{@lab_dfn}/labs", params
  end
end
World(LabResultsStepHelpers)

# Opening a patient context is a forms POST, so the session carries a CSRF
# token as it does in a browser.
Before("@lab_results") do
  enable_forgery_protection!
  Doorkeeper::AccessToken.delete_all
  Doorkeeper::Application.delete_all
  Lakeraven::EHR::AuditEvent.delete_all
  travel_to LabResultsStepHelpers::LAB_TODAY
end

After("@lab_results") do
  travel_back
  restore_forgery_protection!
  Doorkeeper::AccessToken.delete_all
  Doorkeeper::Application.delete_all
  Lakeraven::EHR::AuditEvent.delete_all
end

Given("the patient {string} has these lab specimens in RPMS") do |name, table|
  patient = LabResultsStepHelpers::LAB_PATIENTS.fetch(name)
  @lab_dfn = patient[:dfn]
  RpmsStandIn.answer(RpmsRpc::Patient, :find, @lab_dfn, with: patient.except(:dfn).merge(dfn: @lab_dfn.to_i))
  RpmsStandIn.not_sensitive(@lab_dfn)

  specimens = table.hashes.each_with_index.map { |row, i| lab_specimen_from(row, i) }
                   .sort_by { |s| s[:collected_at] }.reverse
  # As RPMS answers: the specimens collected in the asked range, newest first.
  RpmsStandIn.answer(RpmsRpc::Lab, :results, @lab_dfn) do |_dfn, from:, to: Date.today|
    specimens.select { |s| s[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:deep_dup)
  end
end

Given("the RPMS lab results call fails") do
  RpmsStandIn.answer(RpmsRpc::Lab, :results, @lab_dfn) do |*, **|
    raise RpmsRpc::Client::RpcError, "ORWLRR INTERIMG did not answer"
  end
end

When("a provider opens lab results for the last 90 days") do
  open_lab_results!
end

When("a provider opens lab results") do
  open_lab_results!
end

When("a provider opens lab results for a range with no specimens") do
  open_lab_results!(LabResultsStepHelpers::EMPTY_RANGE)
end

Then("the {word} specimen of {word} is listed before the {word} specimen of {word}") do |first, first_on, second, second_on|
  assert_equal 200, current_response.status, html_response_body[0, 800]
  order = lab_rows.map { |r| [ r["data-test"], r["data-specimen-collected"] ] }
  first_at = order.index([ first, first_on ])
  second_at = order.index([ second, second_on ])
  assert first_at, "expected #{first} of #{first_on} in #{order.inspect}"
  assert second_at, "expected #{second} of #{second_on} in #{order.inspect}"
  assert_operator first_at, :<, second_at
end

Then("each row shows value, units and reference range") do
  expected = { "GLUCOSE" => %w[182 mg/dL 70-110], "POTASSIUM" => %w[4.1 mmol/L 3.5-5.1] }
  assert_equal expected.keys.sort, lab_rows.map { |r| r["data-test"] }.sort
  expected.each do |test_name, parts|
    text = lab_row(test_name).text
    parts.each { |part| assert_includes text, part, "#{test_name} row" }
  end
end

Then("the {word} result is flagged high") do |test_name|
  row = lab_row(test_name)
  assert row, "expected a #{test_name} row"
  assert_equal "High", row.at_css("[data-flag]")&.text.to_s.strip
end

Then("the {word} result carries no flag") do |test_name|
  row = lab_row(test_name)
  assert row, "expected a #{test_name} row"
  assert_equal "", row.at_css("[data-flag]")&.text.to_s.strip
end

Then("no {word} result is shown") do |test_name|
  assert_equal 200, current_response.status, html_response_body[0, 800]
  assert lab_doc.at_css("#lab-results"), "expected the released results table"
  assert_nil lab_row(test_name)
  refute_includes lab_doc.at_css("#lab-results").text, test_name
end

Then("the view says no released results were found for that range") do
  assert_equal 200, current_response.status, html_response_body[0, 800]
  none = lab_doc.at_css("#lab-results-none")
  assert none, "expected #lab-results-none"
  assert_includes none.text, "No released lab results were found"
  assert_includes none.text, LabResultsStepHelpers::EMPTY_RANGE[:from]
  assert_includes none.text, LabResultsStepHelpers::EMPTY_RANGE[:to]
  assert_nil lab_doc.at_css("#lab-results")
end

Then("the view says lab results could not be read") do
  unavailable = lab_doc.at_css("#lab-results-unavailable")
  assert unavailable, "expected #lab-results-unavailable in #{html_response_body[0, 800]}"
  assert_includes unavailable.text, "Lab results could not be loaded."
end

Then("it does not say the patient has no results") do
  refute_includes html_response_body, "No released lab results"
  assert_nil lab_doc.at_css("#lab-results-none")
  assert_nil lab_doc.at_css("#lab-results")
end

Then("the access is recorded against the patient and the provider") do
  assert_equal 200, current_response.status, html_response_body[0, 800]
  refute_nil @lab_audit_floor, "the lab results GET did not record an audit high-water mark"
  events = Lakeraven::EHR::AuditEvent
             .where(entity_type: "Patient", entity_identifier: @lab_dfn)
             .where("id > ?", @lab_audit_floor).order(:id).to_a
  refute_empty events, "expected the lab results read to write an AuditEvent for Patient/#{@lab_dfn}"
  read = events.find do |e|
    e.action == "R" && e.outcome == "0" && e.agent_who_identifier == PatientBannerTestHelper::DUZ
  end
  assert read, "expected a successful read (R/0) by DUZ #{PatientBannerTestHelper::DUZ} among " \
               "#{events.map { |e| [ e.action, e.outcome, e.agent_who_identifier ] }.inspect}"
end
