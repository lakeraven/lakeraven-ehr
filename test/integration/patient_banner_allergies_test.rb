# frozen_string_literal: true

require "test_helper"
require_relative "../support/patient_banner_test_helper"

# Allergies field contract for the persistent patient banner (#466).
class PatientBannerAllergiesTest < ActionDispatch::IntegrationTest
  include PatientBannerTestHelper
  include SupplementalProviderConfigHelper

  setup do
    enable_forgery_protection!
    Lakeraven::EHR::AuditEvent.delete_all
  end

  teardown do
    restore_forgery_protection!
    teardown_oauth!
    Lakeraven::EHR::AuditEvent.delete_all
  end

  # #1304: an NKA assessment is a clinical finding and says so explicitly.
  test "zero loaded allergies show no known allergies on dashboard and chart" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(3)
      seed_nka_allergy_assessment!("3")

      get "#{MOUNT}/dashboard"
      assert_response :ok
      assert_allergies_state!("none-recorded", text_fragment: "No known allergies")
      assert_allergies_no_known_allergies!
      refute_includes response.body, "None recorded"

      setup_chart_bearer!
      get "#{MOUNT}/patients/3", headers: @chart_headers
      assert_response :ok
      assert_allergies_state!("none-recorded", text_fragment: "No known allergies")
      assert_allergies_no_known_allergies!
      refute_includes response.body, "None recorded"
      refute_includes response.body, "No Known Allergies"
    end
  end

  test "allergy source error shows could not be loaded on dashboard and chart" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(1)

      with_allergy_source_raising do
        get "#{MOUNT}/dashboard"
        assert_response :ok
        assert_allergies_state!("not-loaded", text_fragment: "Allergies could not be loaded")
        assert_allergies_could_not_be_loaded!
        refute_includes response.body, "None recorded"
        refute_includes response.body, "No Known Allergies"

        setup_chart_bearer!
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_state!("not-loaded", text_fragment: "Allergies could not be loaded")
        assert_allergies_could_not_be_loaded!
        refute_includes response.body, "None recorded"
        refute_includes response.body, "No Known Allergies"
      end
    end
  end

  # #1304 scenario "Read failed": a broker error on the allergy read.
  test "allergy read raising a broker RpcError shows could not be loaded on dashboard and chart" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(1)

      with_allergy_source_raising(RpmsRpc::Client::RpcError.new("synthetic broker fault")) do
        get "#{MOUNT}/dashboard"
        assert_response :ok
        assert_allergies_could_not_be_loaded!
        refute_includes response.body, "None recorded"
        refute_includes response.body, "synthetic broker fault"

        setup_chart_bearer!
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_could_not_be_loaded!
        refute_includes response.body, "None recorded"
      end
    end
  end

  # #1304 scenario "Read failed": the allergy read times out.
  test "allergy read timing out shows could not be loaded in the warning style on dashboard and chart" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(1)

      with_allergy_source_raising(Timeout::Error.new("synthetic timeout")) do
        get "#{MOUNT}/dashboard"
        assert_response :ok
        assert_allergies_could_not_be_loaded!
        refute_includes response.body, "None recorded"

        setup_chart_bearer!
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_could_not_be_loaded!
        refute_includes response.body, "None recorded"
      end
    end
  end

  # #1304 scenario "Withheld": RPMS refuses the allergy read (for example a
  # sensitive-record refusal). The list is withheld, never shown as empty.
  test "allergy read refused by RPMS shows the list withheld on dashboard and chart" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(1)

      with_allergy_source_raising(RpmsRpc::Client::RpcRefusedError.new("synthetic refusal")) do
        get "#{MOUNT}/dashboard"
        assert_response :ok
        assert_allergies_withheld!
        refute_includes response.body, "None recorded"
        refute_includes response.body, "synthetic refusal"
        refute_includes allergies_field_node.text, "Penicillin"

        setup_chart_bearer!
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_withheld!
        refute_includes response.body, "None recorded"
        refute_includes response.body, "synthetic refusal"
        refute_includes allergies_field_node.text, "Penicillin"
      end
    end
  end

  # #1304: the pinned rpms-rpc cannot tell a real "no assessment" marker from an
  # empty or mangled reply, so this slice must not claim "never assessed".
  test "unassessed allergy answer shows could not be loaded, never no assessment recorded nor no known allergies" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(4)
      answer_allergy_assessment!("4", assessed: false, nka: false)

      get "#{MOUNT}/dashboard"
      assert_response :ok
      assert_allergies_could_not_be_loaded!
      refute_includes response.body, "No allergy assessment recorded"
      refute_includes response.body, "None recorded"

      setup_chart_bearer!
      get "#{MOUNT}/patients/4", headers: @chart_headers
      assert_response :ok
      assert_allergies_could_not_be_loaded!
      refute_includes response.body, "No allergy assessment recorded"
      refute_includes response.body, "None recorded"
    end
  end

  test "withheld allergies without read scope show the list withheld on dashboard and chart" do
    with_demo_clinical_seeds do
      scopes = BANNER_SCOPES.gsub("user/AllergyIntolerance.read", "").squeeze(" ")
      sign_in_clinician!(scopes: scopes)
      open_patient_context!(1)

      get "#{MOUNT}/dashboard"
      assert_response :ok
      assert_allergies_state!("withheld", text_fragment: "Allergy list withheld")
      assert_allergies_withheld!
      refute_includes response.body, "None recorded"

      narrow = CHART_SCOPES.gsub("system/*.read", "system/Patient.read system/Condition.read")
      setup_chart_bearer!(scopes: narrow)
      get "#{MOUNT}/patients/1", headers: @chart_headers
      assert_response :ok
      assert_allergies_state!("withheld", text_fragment: "Allergy list withheld")
      assert_allergies_withheld!
      refute_includes response.body, "None recorded"
      refute_includes response.body, "No Known Allergies"
    end
  end

  # Amendment (#1304 gate): entries missing after the egress filter are
  # absence of data, not a refusal. Calling it withheld would single out
  # patients whose every allergy is protected.
  test "part2 egress filter dropping allergies shows could not be loaded on chart, not withheld" do
    with_demo_clinical_seeds do
      setup_chart_bearer!
      with_egress_bundle_after_filter(->(payload) { strip_allergy_intolerances_from_bundle(payload) }) do
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_state!("not-loaded", text_fragment: "Allergies could not be loaded")
        assert_allergies_could_not_be_loaded!
        refute_includes allergies_field_node.text, "Allergy list withheld"
        refute_includes response.body, "None recorded"
        refute_includes response.body, "No Known Allergies"
      end
    end
  end

  # #1304: an RPC the server does not offer is a read that could not be
  # loaded, not a list RPMS withheld.
  test "allergy read raising RpcNotAvailableError shows could not be loaded on dashboard and chart, not withheld" do
    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(1)

      with_allergy_source_raising(RpmsRpc::Client::RpcNotAvailableError.new("synthetic rpc missing")) do
        get "#{MOUNT}/dashboard"
        assert_response :ok
        assert_allergies_could_not_be_loaded!
        refute_includes allergies_field_node.text, "Allergy list withheld"
        refute_includes response.body, "synthetic rpc missing"

        setup_chart_bearer!
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_could_not_be_loaded!
        refute_includes allergies_field_node.text, "Allergy list withheld"
        refute_includes response.body, "synthetic rpc missing"
      end
    end
  end

  # #1304: a withheld list has an unknown total. The chart's count badge is a
  # dash, never "(0)", which would read as an empty list.
  test "refused allergy read shows the chart allergy count as a dash, never zero" do
    with_demo_clinical_seeds do
      setup_chart_bearer!
      with_allergy_source_raising(RpmsRpc::Client::RpcRefusedError.new("synthetic refusal")) do
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_withheld!
        assert_chart_allergy_count_badge!("(—)")
      end
    end
  end

  test "chart without allergy read scope shows the allergy count as a dash, never zero" do
    with_demo_clinical_seeds do
      narrow = CHART_SCOPES.gsub("system/*.read", "system/Patient.read system/Condition.read")
      setup_chart_bearer!(scopes: narrow)
      get "#{MOUNT}/patients/1", headers: @chart_headers
      assert_response :ok
      assert_allergies_withheld!
      assert_chart_allergy_count_badge!("(—)")
    end
  end

  # #1304: NKA is allowed only when the egress filter handed back a countable
  # allergy bundle. A Bundle without entry, or an OperationOutcome, proves
  # nothing passed whole.
  [
    [ "a Bundle with no entry", { resourceType: "Bundle" } ],
    [ "an OperationOutcome", { resourceType: "OperationOutcome", issue: [] } ]
  ].each do |label, answer|
    test "NKA reading whose egress filter answered #{label} shows could not be loaded on dashboard, never no known allergies" do
      with_demo_clinical_seeds do
        sign_in_clinician!
        open_patient_context!(3)
        seed_nka_allergy_assessment!("3")

        with_egress_bundle_after_filter(->(payload) { allergy_bundle?(payload) ? answer : payload }) do
          get "#{MOUNT}/dashboard"
          assert_response :ok
          assert_allergies_could_not_be_loaded!
          refute_includes allergies_field_node.text, "No known allergies"
          refute_includes allergies_field_classes, ALLERGY_NONE_CLASS
        end
      end
    end
  end

  # #1304 gate (round 3): the chart's parity with the dashboard. On the chart
  # page the egress filter sees the whole chart bundle; when its answer for
  # that bundle is not a countable bundle, nothing proves the NKA reading
  # passed whole, so the chart must not reassure.
  [
    [ "an OperationOutcome", { resourceType: "OperationOutcome", issue: [] } ],
    [ "a Bundle with no entry", { resourceType: "Bundle" } ],
    [ "a Bundle whose entry is nil", { resourceType: "Bundle", entry: nil } ]
  ].each do |label, answer|
    test "NKA chart whose egress filter answered #{label} for the chart bundle shows could not be loaded, never no known allergies" do
      with_demo_clinical_seeds do
        seed_nka_allergy_assessment!("3")
        setup_chart_bearer!

        with_egress_bundle_after_filter(->(payload) { chart_bundle?(payload) ? answer : payload }) do
          get "#{MOUNT}/patients/3", headers: @chart_headers
          assert_response :ok
          assert_allergies_could_not_be_loaded!
          refute_includes allergies_field_status_text, "No known allergies"
          refute_includes allergies_field_classes, ALLERGY_NONE_CLASS
          assert_chart_allergy_count_badge!("(—)")
        end
      end
    end
  end

  # Control for the tests above: a filter that hands the chart bundle back
  # unchanged leaves the NKA reading explicit and green.
  test "NKA chart whose egress filter passes the chart bundle unchanged shows no known allergies" do
    with_demo_clinical_seeds do
      seed_nka_allergy_assessment!("3")
      setup_chart_bearer!

      with_egress_bundle_after_filter(->(payload) { payload }) do
        get "#{MOUNT}/patients/3", headers: @chart_headers
        assert_response :ok
        assert_allergies_no_known_allergies!
        assert_includes allergies_field_classes, ALLERGY_NONE_CLASS
      end
    end
  end

  private

  def assert_chart_allergy_count_badge!(expected)
    heading = Nokogiri::HTML(response.body).at_css("#chart-allergies-heading")
    assert heading, "Expected the chart's allergy section heading"
    badge = heading.at_css("span")
    assert badge, "Expected the chart's allergy count badge"
    assert_equal expected, badge.text.strip
    refute_equal "(0)", badge.text.strip
  end

  # The banner's allergy bundle: a Bundle whose entries are all
  # AllergyIntolerance (an NKA bundle has none). The Patient and the
  # chart's whole bundle pass through untouched.
  def allergy_bundle?(payload)
    return false unless payload.is_a?(Hash)
    return false unless (payload[:resourceType] || payload["resourceType"]) == "Bundle"

    entries = payload[:entry] || payload["entry"]
    entries.is_a?(Array) && entries.all? do |entry|
      resource = entry[:resource] || entry["resource"]
      (resource[:resourceType] || resource["resourceType"]) == "AllergyIntolerance"
    end
  end

  # The chart page's whole bundle: it carries the Patient resource.
  def chart_bundle?(payload)
    return false unless payload.is_a?(Hash)

    entries = payload[:entry] || payload["entry"]
    entries.is_a?(Array) && entries.any? do |entry|
      resource = entry[:resource] || entry["resource"]
      resource.is_a?(Hash) && (resource[:resourceType] || resource["resourceType"]) == "Patient"
    end
  end
end
