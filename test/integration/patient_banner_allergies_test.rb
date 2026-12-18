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

  test "part2 egress filter dropping allergies shows the list withheld on chart" do
    with_demo_clinical_seeds do
      setup_chart_bearer!
      with_egress_bundle_after_filter(->(payload) { strip_allergy_intolerances_from_bundle(payload) }) do
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        assert_allergies_state!("withheld", text_fragment: "Allergy list withheld")
        assert_allergies_withheld!
        refute_includes response.body, "None recorded"
        refute_includes response.body, "No Known Allergies"
      end
    end
  end
end
