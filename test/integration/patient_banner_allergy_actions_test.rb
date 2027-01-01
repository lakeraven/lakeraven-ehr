# frozen_string_literal: true

require "test_helper"
require_relative "../support/progress_note_test_helper"

# #1304: "No known allergies" in the banner's allergy field is a clinical
# finding RPMS recorded. The chart's action for recording NKA sits inside
# that field, so it is labelled "Record no known allergies": the field's
# whole text, actions included, never says "No known allergies" when the
# list was refused or could not be loaded.
class PatientBannerAllergyActionsTest < ActionDispatch::IntegrationTest
  include ProgressNoteTestHelper

  DFN = "1"
  CHART = "#{MOUNT}/patients/#{DFN}".freeze
  # PROVIDER holds allergy.record, so the banner offers its allergy actions.
  KEYS = %w[provider].freeze
  NKA_STATUS = "No known allergies"
  RECORD_NKA = "Record no known allergies"

  setup { enable_forgery_protection! }

  teardown do
    restore_forgery_protection!
    teardown_oauth!
  end

  def open_chart_as_allergy_recorder!
    sign_in_with_keys!(KEYS)
    open_patient_context!(DFN)
    get CHART
    assert_response :ok
  end

  def assert_record_nka_action_without_nka_status!
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    refute_includes field.text, NKA_STATUS,
                    "the allergy field must not say No known allergies unless RPMS recorded NKA"
    buttons = field.css("button, input[type=submit]").map { |node| (node.text.presence || node["value"]).to_s.strip }
    assert_includes buttons, RECORD_NKA, "the NKA recording action is labelled #{RECORD_NKA.inspect}"
  end

  test "refused allergy read: the allergy field never says No known allergies, and offers Record no known allergies" do
    with_demo_clinical_seeds do
      with_allergy_source_raising(RpmsRpc::Client::RpcRefusedError.new("synthetic refusal")) do
        open_chart_as_allergy_recorder!

        assert_allergies_withheld!
        assert_record_nka_action_without_nka_status!
      end
    end
  end

  test "timed-out allergy read: the allergy field never says No known allergies, and offers Record no known allergies" do
    with_demo_clinical_seeds do
      with_allergy_source_raising(Timeout::Error.new("synthetic timeout")) do
        open_chart_as_allergy_recorder!

        assert_allergies_could_not_be_loaded!
        assert_record_nka_action_without_nka_status!
      end
    end
  end
end
