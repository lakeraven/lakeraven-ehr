# frozen_string_literal: true

require "nokogiri"
require_relative "../../test/support/patient_banner_test_helper"
require_relative "../../test/support/health_summary_report_text"

# The patient's RPMS health summary in the chart
# (features/health_summary/health_summary.feature, #1339). On the stand-in:
# RpmsRpc::HealthSummary answers in the broker client's own shapes, so
# HealthSummaryGateway and the page run end to end.
module HealthSummarySteps
  include PatientBannerTestHelper

  HEALTH_SUMMARY_SCOPES = "#{PatientBannerTestHelper::BANNER_SCOPES} user/DocumentReference.read".freeze

  # Synthetic names to demo-site patients (features/support/rpms_demo_site.rb).
  HEALTH_SUMMARY_PATIENTS = { "DEMO,ALICE" => "4" }.freeze

  def hs_page = Nokogiri::HTML(html_response_body)

  def hs_dfn = @hs_dfn ||= HEALTH_SUMMARY_PATIENTS.fetch("DEMO,ALICE")

  def hs_path = "#{PatientBannerTestHelper::MOUNT}/patients/#{hs_dfn}/health_summary"

  def hs_summary_calls = RpmsStandIn.calls(RpmsRpc::HealthSummary, :for_patient)

  def hs_open_as_provider!
    sign_in_clinician!(scopes: HEALTH_SUMMARY_SCOPES)
    open_patient_context!(hs_dfn)
    @hs_audit_floor = Lakeraven::EHR::AuditEvent.maximum(:id).to_i
  end
end
World(HealthSummarySteps)

Before("@health_summary") { enable_forgery_protection! }
After("@health_summary") do
  restore_forgery_protection!
  teardown_oauth!
end

Given("the site defines the health summary types {string} and {string}") do |first, second|
  RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types,
                     with: [ { ien: "7", name: first }, { ien: "9", name: second } ])
end

Given("the patient {string} has an {string} summary with sections {string} and {string}") do |name, type, first, second|
  @hs_dfn = HealthSummarySteps::HEALTH_SUMMARY_PATIENTS.fetch(name)
  sections = [ { name: first, content: "#{first} text for #{name}\n" }, { name: second, content: "#{second} text\n" } ]
  @hs_shown_sections = sections.map { |s| s[:name] }
  # The summary of the type asked for, as the broker client answers it.
  RpmsStandIn.answer(RpmsRpc::HealthSummary, :for_patient, @hs_dfn) do |_dfn, summary_type: type, **|
    { type: summary_type, generated_at: Time.new(2026, 12, 1, 9, 0, 0),
      sections: sections.map(&:dup), raw_content: HealthSummaryReportText.report(summary_type, sections) }
  end
end

Given("the RPMS health summary call fails") do
  RpmsStandIn.answer(RpmsRpc::HealthSummary, :for_patient, hs_dfn) do |*, **|
    raise RpmsRpc::Client::RpcError, "HS-BROKER-FAULT-5521"
  end
end

When("a provider opens the health summary") do
  hs_open_as_provider!
  get hs_path
end

When("a provider chooses the {string} summary type") do |type|
  hs_open_as_provider!
  get hs_path
  form = hs_page.at_css("form#health-summary-type-picker")
  refute_nil form, "no form#health-summary-type-picker in: #{html_response_body[0, 600]}"
  options = form.css("select[name=type] option").map { |o| (o["value"] || o.text).strip }
  assert_includes options, type
  get form["action"], { type: type }
end

When("a provider asks for the summary type {string}") do |type|
  hs_open_as_provider!
  get hs_path, { type: type }
end

Then("the {string} summary is shown") do |type|
  assert_equal 200, current_response.status, html_response_body[0, 800]
  assert_equal type, hs_page.at_css("#health-summary")&.[]("data-summary-type")
end

Then("it has the sections {string} and {string}") do |first, second|
  headings = hs_page.css("#health-summary section.health-summary-section").map do |section|
    section.at_css("h1, h2, h3, h4, h5, h6")&.text&.strip
  end
  assert_equal [ first, second ], headings
end

Then("the {string} summary is requested for the patient") do |type|
  call = hs_summary_calls.last
  refute_nil call, "no health summary was requested"
  assert_equal [ hs_dfn ], call[:args].map(&:to_s)
  assert_equal type, call[:kwargs][:summary_type]
end

Then("the view says that summary type is not defined at this site") do
  assert_equal 422, current_response.status, html_response_body[0, 800]
  assert_match(/not defined at this site/i, hs_page.at_css("#health-summary-unknown-type")&.text.to_s)
end

Then("no summary is requested") do
  assert_empty hs_summary_calls
  assert_nil hs_page.at_css("#health-summary")
end

Then("the view says the health summary could not be read") do
  assert_equal 503, current_response.status, html_response_body[0, 800]
  assert_match(/could not be read/i, hs_page.at_css("#health-summary-unreadable")&.text.to_s)
  refute_includes html_response_body, "HS-BROKER-FAULT-5521"
end

Then("no partial summary is shown as complete") do
  assert_nil hs_page.at_css("#health-summary")
  assert_empty hs_page.css("section.health-summary-section")
  refute_match(/no sections/i, html_response_body)
end

Then("the health summary access is recorded against the patient and the provider") do
  assert_equal 200, current_response.status, html_response_body[0, 800]
  recorded = Lakeraven::EHR::AuditEvent.where("id > ?", @hs_audit_floor.to_i)
                                       .where(entity_identifier: hs_dfn,
                                              agent_who_identifier: PatientBannerTestHelper::DUZ)
  assert recorded.exists?, "no AuditEvent for patient #{hs_dfn} by #{PatientBannerTestHelper::DUZ} after the open"
end
