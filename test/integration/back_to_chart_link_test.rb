# frozen_string_literal: true

require "test_helper"
require_relative "../support/patient_banner_test_helper"
require_relative "../support/consent_write_test_helper"

# Issue #1309: every page reached from an open patient's chart links back to
# it. The link lives once, in the shared patient banner (#patient-banner).
class BackToChartLinkTest < ActionDispatch::IntegrationTest
  include ConsentWriteTestHelper # includes PatientBannerTestHelper

  LINK_TEXT = "Back to chart"
  SCREENING_DFN = "1"
  VISIT = "2090061"
  GAD7 = Lakeraven::EHR::ScreeningInstrument::GAD7
  CONCEPT = {
    term: "Major depressive disorder", preferred_term: "Major depressive disorder",
    concept_id: "370143000", dts_id: "370143", fsn: "Major depressive disorder (disorder)",
    icd: [ "F32.9" ], prompt_laterality: false, default_status: nil,
    requires_episodicity: false, prompt_abnormal_finding: false, selectable: true
  }.freeze
  # Everything the pages below need, in one clinician credential.
  ALL_SCOPES = [
    BANNER_SCOPES, "user/Consent.read", "user/Consent.write", "user/Immunization.read",
    "user/Encounter.read", SCREENING_SCOPES
  ].join(" ")

  setup do
    enable_forgery_protection!
    Lakeraven::EHR::LoginThrottle.reset!
    Lakeraven::EHR::AuditEvent.delete_all
    @original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! do |rpms|
      LakeravenDemoSeeds.seed(rpms)
      rpms.answer(RpmsRpc::Immunization, :forecast, "1", with: [ { vaccine: "Td", status: "DUE NOW", risk_based: false } ])
      rpms.answer(RpmsRpc::Immunization, :forecast, "2", with: [ { vaccine: "Td", status: "DUE NOW", risk_based: false } ])
    end
    RpmsStandIn.answer(Lakeraven::EHR::TerminologyGateway, :search,
                       with: Lakeraven::EHR::TerminologyGateway::Search.new(concepts: [ CONCEPT ], may_have_more: false))
    RpmsStandIn.answer(Lakeraven::EHR::TerminologyGateway, :words_starting, with: [])
    RpmsStandIn.answer(Lakeraven::EHR::TerminologyGateway, :concept, with: CONCEPT)
    Lakeraven::EHR::ConsentTemplate.install_defaults!
  end

  teardown do
    restore_forgery_protection!
    teardown_oauth!
    Lakeraven::EHR::ScreeningResponse.delete_all
    Lakeraven::EHR::AuditEvent.delete_all
    Lakeraven::EHR::SignedConsent.delete_all if Lakeraven::EHR::SignedConsent.table_exists?
    Lakeraven::EHR::ConsentTemplate.delete_all if Lakeraven::EHR::ConsentTemplate.table_exists?
    Lakeraven::EHR::LoginThrottle.reset!
    RpmsStandIn.reset!
    RpmsRpc.configure { |c| c.client = @original_client }
  end

  def open_patient!(dfn, scopes: ALL_SCOPES)
    sign_in_clinician!(scopes: scopes, keys: [ :behavioral_health_user ])
    open_patient_context!(dfn)
  end

  def seed_open_visit!(dfn)
    now = Time.now # rubocop:disable Rails/TimeZone
    at = Time.new(now.year, now.month, now.day, 9, 30) # rubocop:disable Rails/TimeZone
    RpmsStandIn.answer(RpmsRpc::Encounter, :visits, dfn.to_s, with: [
      { visit_ien: VISIT.to_i, location_ien: 40, location: "Riverbend Behavioral Health", service_category: "A",
        category: "AMBULATORY", datetime: at, locked: false, provider_ien: 9001,
        provider: "TESTPROVIDER,ALPHA", standalone: nil }
    ])
  end

  def create_screening!(dfn)
    seed_open_visit!(dfn)
    post "#{MOUNT}/patients/#{dfn}/screenings", params: {
      instrument: GAD7.key, encounter_ien: VISIT,
      answers: GAD7.link_ids.index_with { 1 }, authenticity_token: csrf_token
    }
    assert Lakeraven::EHR::ScreeningResponse.exists?, "setup: the screening was not recorded (#{response.status})"
    Lakeraven::EHR::ScreeningResponse.last.id
  end

  def banner_links
    doc = Nokogiri::HTML(html_response_body)
    doc.css("#patient-banner a").select { |a| a.text.strip == LINK_TEXT }
  end

  def all_links
    Nokogiri::HTML(html_response_body).css("a").select { |a| a.text.strip == LINK_TEXT }
  end

  def assert_back_to_chart!(dfn)
    assert_response :ok
    assert patient_banner_node, "expected #patient-banner"
    links = banner_links
    assert_equal 1, links.size, "expected exactly one '#{LINK_TEXT}' link inside #patient-banner"
    assert_equal "#{MOUNT}/patients/#{dfn}", links.first["href"]
    assert_equal 1, all_links.size, "the link lives once, in the banner"
  end

  def refute_back_to_chart_anywhere!
    assert_empty all_links.map { |a| a["href"] }, "expected no '#{LINK_TEXT}' link on the page"
  end

  test "the screenings list links back to the chart" do
    open_patient!(1)
    get "#{MOUNT}/patients/1/screenings"
    assert_back_to_chart!(1)
  end

  test "a new screening links back to the chart" do
    open_patient!(1)
    seed_open_visit!(1)
    get "#{MOUNT}/patients/1/screenings/new", params: { instrument: "phq-9", encounter_ien: VISIT }
    assert_back_to_chart!(1)
  end

  test "a screening links back to the chart" do
    open_patient!(1)
    id = create_screening!(1)
    get "#{MOUNT}/patients/1/screenings/#{id}"
    assert_back_to_chart!(1)
  end

  test "a new consent links back to the chart" do
    open_patient!(3)
    get "#{MOUNT}/patients/3/consents/new"
    assert_back_to_chart!(3)
  end

  test "the immunization forecast links back to the chart" do
    open_patient!(1)
    get "#{MOUNT}/patients/1/immunizations/due"
    assert_back_to_chart!(1)
  end

  test "Find a diagnosis search results link back to the chart" do
    open_patient!(1)
    get "#{MOUNT}/diagnosis_search", params: { q: "depress" }
    assert_response :ok
    assert_includes html_response_body, "Major depressive disorder", "setup: the stand-in results are shown"
    assert_back_to_chart!(1)
  end

  test "a Find a diagnosis concept links back to the chart" do
    open_patient!(1)
    get "#{MOUNT}/diagnosis_search/concepts/370143"
    assert_includes html_response_body, "Major depressive disorder", "setup: the concept is shown"
    assert_back_to_chart!(1)
  end

  test "with no patient open Find a diagnosis has no Back to chart link" do
    sign_in_clinician!(scopes: ALL_SCOPES)
    get "#{MOUNT}/diagnosis_search", params: { q: "depress" }
    assert_response :ok
    assert_empty_banner!
    refute_includes html_response_body, LINK_TEXT
  end

  test "the chart page itself has no Back to chart link in the banner" do
    open_patient!(1)
    get "#{MOUNT}/patients/1"
    assert_response :ok
    assert patient_banner_node, "expected #patient-banner"
    assert_empty banner_links
  end

  test "when the route names another patient than the open one there is no Back to chart link at all" do
    open_patient!(1)
    get "#{MOUNT}/patients/2/screenings"
    assert_includes html_response_body, "Patient #2 is not open"
    refute_back_to_chart_anywhere!
    refute_includes html_response_body, "#{MOUNT}/patients/1\""
  end

  test "the link never names a patient other than the open one" do
    open_patient!(1)
    other = Lakeraven::EHR::PatientRepository.find(2)
    assert other, "setup: patient 2 resolves"
    singleton = Lakeraven::EHR::PatientRepository.singleton_class
    original = singleton.instance_method(:find)
    Lakeraven::EHR::PatientRepository.define_singleton_method(:find) { |*_args, **_kw| other }
    begin
      get "#{MOUNT}/patients/1/screenings"
    ensure
      singleton.send(:remove_method, :find)
      singleton.send(:define_method, :find, original)
    end
    refute_back_to_chart_anywhere!
    assert_empty Nokogiri::HTML(html_response_body).css("a").select { |a| a["href"].to_s.include?("#{MOUNT}/patients/2") }
  end

  test "a closed banner has no Back to chart link" do
    open_patient!(1, scopes: "user/QuestionnaireResponse.read user/QuestionnaireResponse.write")
    get "#{MOUNT}/dashboard"
    assert_response :ok
    assert_banner_patient_details_unavailable!
    refute_back_to_chart_anywhere!
  end

  test "a dfn in the query string never changes where the link goes" do
    open_patient!(1)
    get "#{MOUNT}/diagnosis_search", params: { q: "depress", dfn: "2" }
    assert_back_to_chart!(1)
    assert_empty all_links.select { |a| a["href"].to_s.include?("/patients/2") }
  end
end
