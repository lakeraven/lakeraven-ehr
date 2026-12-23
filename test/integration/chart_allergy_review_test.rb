# frozen_string_literal: true

require "test_helper"

# Allergy list review shown on the chart (#1302). The last ALLERGY LIST
# REVIEWED (V UPDATED/REVIEWED, #9000010.54) is shown in the allergy section,
# read through RpmsRpc::ClinicalReview.for_visit. Read only. Synthetic data.
class ChartAllergyReviewTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  PATIENT_DFN = "4"
  REVIEW = { visit_ien: 4, visit_date: "DEC 01, 2026@09:00", reviewed_at: "DEC 01, 2026@09:15",
             reviewed_by: "PROVIDER,SYNTHETIC", location: "SYNTHETIC CLINIC" }.freeze
  MARKER = "SECRET-BROKER-DETAIL"
  GATEWAY = Lakeraven::EHR::ClinicalReviewGateway
  ELEMENT = "section#chart-allergies #chart-allergy-review"

  setup do
    @original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
    setup_smart_auth(scopes: "system/*.read")
  end

  teardown do
    teardown_smart_auth
    RpmsRpc.configure { |c| c.client = @original_client }
  end

  test "the last review is shown beside the allergy list, read through ClinicalReview.for_visit" do
    visit = { visit_ien: 4, datetime: Time.utc(2026, 12, 1, 9), location: "SYNTHETIC CLINIC", locked: false }
    review_row = { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00",
                   entered_at: "DEC 01, 2026@09:15", entered_by: "PROVIDER,SYNTHETIC", event_at: "",
                   encounter_provider: "PROVIDER,SYNTHETIC" }
    asked = []
    restore = StubHelpers.install_singleton_method(RpmsRpc::ClinicalReview, :for_visit) do |dfn, visit_ien|
      asked << [ dfn.to_s, visit_ien.to_s ]
      [ review_row ]
    end
    StubHelpers.with_stub(Lakeraven::EHR::EncounterGateway, :visits, [ visit ]) do
      with_forbidden_writes { get_chart_html }
    end

    assert_reviewed_shown
    assert_equal [ [ PATIENT_DFN, "4" ] ], asked
  ensure
    restore&.call
  end

  test "the review the gateway answers is shown with its date, visit and reviewer" do
    StubHelpers.with_recording_stub(GATEWAY, :last_allergy_review, REVIEW) do |calls|
      with_forbidden_writes { get_chart_html }
      assert_reviewed_shown
      assert_equal [ PATIENT_DFN ], calls.map { |call| call[:args].first.to_s }
    end
  end

  # Amended scenario 2 (fail closed): VISITLST does not list every visit (PCC
  # data entry's event visits, on which RPMS can file ALLERGY LIST REVIEWED),
  # so no review found on the listed visits is unknown, never "not reviewed".
  test "no review found shows Review status could not be read, never not reviewed" do
    StubHelpers.with_stub(GATEWAY, :last_allergy_review, nil) do
      with_forbidden_writes { get_chart_html }
    end
    assert_unreadable_shown
  end

  {
    "a problem list review only" => [ { ien: 13, action: "7~PROBLEM LIST REVIEWED", kind: "P",
                                        visit_date: "DEC 01, 2026@09:00", entered_at: "DEC 01, 2026@09:20",
                                        entered_by: "PROVIDER,SYNTHETIC", event_at: "",
                                        encounter_provider: "PROVIDER,SYNTHETIC" } ],
    "no rows" => []
  }.each do |label, rows|
    test "listed visits with #{label} show Review status could not be read through the real gateway, never not reviewed" do
      visits = [ { visit_ien: 4, datetime: Time.utc(2026, 12, 1, 9), location: "SYNTHETIC CLINIC", locked: false },
                 { visit_ien: 3, datetime: Time.utc(2026, 11, 1, 9), location: "SYNTHETIC CLINIC B", locked: false } ]
      asked = []
      restore = StubHelpers.install_singleton_method(RpmsRpc::ClinicalReview, :for_visit) do |dfn, visit_ien|
        asked << [ dfn.to_s, visit_ien.to_s ]
        rows
      end
      StubHelpers.with_stub(Lakeraven::EHR::EncounterGateway, :visits, visits) do
        with_forbidden_writes { get_chart_html }
      end

      assert_unreadable_shown
      assert_equal [ [ PATIENT_DFN, "4" ], [ PATIENT_DFN, "3" ] ], asked
    ensure
      restore&.call
    end
  end

  # PCC data entry (ALR1^APCDAALG) files the reviewer as ENCOUNTER PROVIDER and
  # the review date as EVENT DATE; ENTERED BY is the data-entry clerk.
  test "a PCC-keyed review names the encounter provider and the event date, not the clerk" do
    visit = { visit_ien: 4, datetime: Time.utc(2026, 12, 2, 8), location: "SYNTHETIC CLINIC", locked: false }
    review_row = { ien: 15, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 02, 2026@08:00",
                   entered_at: "DEC 03, 2026@14:00", entered_by: "CLERK,SYNTHETIC", event_at: "DEC 02, 2026@08:00",
                   encounter_provider: "PROVIDER,SYNTHETIC" }
    restore = StubHelpers.install_singleton_method(RpmsRpc::ClinicalReview, :for_visit) { |*| [ review_row ] }
    StubHelpers.with_stub(Lakeraven::EHR::EncounterGateway, :visits, [ visit ]) do
      with_forbidden_writes { get_chart_html }
    end

    assert_response :ok
    assert_select "#{ELEMENT}[data-review-state=?]", "reviewed", count: 1 do |elements|
      assert_equal "Allergy list last reviewed DEC 02, 2026@08:00 by PROVIDER,SYNTHETIC, " \
                   "on the visit of DEC 02, 2026@08:00 at SYNTHETIC CLINIC", elements.first.text.squish
    end
    refute_includes response.body, "CLERK,SYNTHETIC"
    refute_includes response.body, "DEC 03, 2026@14:00"
  ensure
    restore&.call
  end

  # Resolved at run time: UnusableAnswer does not exist before the build.
  {
    "RpmsRpc::Client::ConnectionError" => -> { RpmsRpc::Client::ConnectionError },
    "RpmsRpc::Error" => -> { RpmsRpc::Error },
    "ClinicalReviewGateway::UnusableAnswer" => -> { GATEWAY::UnusableAnswer },
    "RuntimeError" => -> { RuntimeError }
  }.each do |label, error|
    test "#{label} on the review read shows Review status could not be read, never reviewed or not reviewed" do
      with_raising_gateway(error.call) { get_chart_html }
      assert_response :ok
      assert_select "#{ELEMENT}[data-review-state=?]", "unreadable", text: /Review status could not be read/
      refute_includes response.body, "Allergy list last reviewed"
      refute_includes response.body, "Allergy list not reviewed"
      refute_includes response.body, MARKER, "the exception message must not reach the page"
    end
  end

  test "the reviewer's name is escaped" do
    StubHelpers.with_stub(GATEWAY, :last_allergy_review, REVIEW.merge(reviewed_by: "<b>X</b>")) { get_chart_html }
    assert_select "#{ELEMENT}[data-review-state=?]", "reviewed", text: /<b>X<\/b>/
    assert_select "#{ELEMENT} b", count: 0
  end

  test "no review element when the backend does not provide pcc_screens" do
    with_raising_gateway(Lakeraven::EHR::FeatureUnavailable.new(:pcc_screens)) { get_chart_html }
    assert_response :ok
    assert_select "section#chart-allergies", count: 1
    assert_select "#chart-allergy-review", count: 0
  end

  test "no review element when the access cannot read AllergyIntolerance" do
    teardown_smart_auth
    setup_smart_auth(scopes: "system/Patient.read")
    StubHelpers.with_stub(GATEWAY, :last_allergy_review, REVIEW) { get_chart_html }
    assert_response :ok
    assert_select "#chart-allergy-review", count: 0
    refute_includes response.body, "PROVIDER,SYNTHETIC"
  end

  # The review line shows the visit's date and location (Encounter data).
  test "no review element and no review read when the access cannot read Encounter" do
    teardown_smart_auth
    setup_smart_auth(scopes: "system/Patient.read system/AllergyIntolerance.read")
    StubHelpers.with_recording_stub(GATEWAY, :last_allergy_review, REVIEW) do |calls|
      get_chart_html
      assert_response :ok
      assert_select "#chart-allergy-review", count: 0
      refute_includes response.body, "PROVIDER,SYNTHETIC"
      assert_empty calls, "the review must not be read without Encounter access"
    end
  end

  private

  def get_chart_html
    get "/lakeraven-ehr/patients/#{PATIENT_DFN}", headers: @headers
  end

  def assert_reviewed_shown
    assert_response :ok
    assert_select ELEMENT, count: 1
    assert_select "#{ELEMENT}[data-review-state=?]", "reviewed" do |element|
      text = element.text
      [ "Allergy list last reviewed", "DEC 01, 2026@09:15", "DEC 01, 2026@09:00", "PROVIDER,SYNTHETIC" ].each do |part|
        assert_includes text, part
      end
    end
    refute_includes response.body, "Allergy list not reviewed"
  end

  def assert_unreadable_shown
    assert_response :ok
    assert_select ELEMENT, count: 1
    assert_select "#{ELEMENT}[data-review-state=?]", "unreadable", count: 1 do |elements|
      assert_equal "Review status could not be read", elements.first.text.squish
    end
    assert_no_match(/not reviewed/i, response.body)
    refute_includes response.body, "Allergy list last reviewed"
  end

  # The chart reads only: it never files a review.
  def with_forbidden_writes
    restore = StubHelpers.install_singleton_method(RpmsRpc::ClinicalReview, :record) { |*| raise "record called" }
    StubHelpers.with_recording_stub(GATEWAY, :allergies_reviewed, nil) do |calls|
      yield
      assert_empty calls, "the chart must not call allergies_reviewed"
    end
  ensure
    restore&.call
  end

  def with_raising_gateway(error)
    restore = StubHelpers.install_singleton_method(GATEWAY, :last_allergy_review) do |*|
      error.is_a?(Exception) ? raise(error) : raise(error, MARKER)
    end
    yield
  ensure
    restore&.call
  end
end
