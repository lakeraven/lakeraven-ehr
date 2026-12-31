# frozen_string_literal: true

require "test_helper"

class FhirTokenSearchParametersTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"
  ROWS = [
    [ "MedicationRequest", "status", "active", "http://hl7.org/fhir/CodeSystem/medicationrequest-status|active", :med ],
    [ "MedicationRequest", "intent", "order", "http://hl7.org/fhir/CodeSystem/medicationrequest-intent|order", :med ],
    [ "Condition", "category", "problem-list-item", "http://terminology.hl7.org/CodeSystem/condition-category|problem-list-item", :cond ],
    [ "Condition", "clinical-status", "active", "http://terminology.hl7.org/CodeSystem/condition-clinical|active", :cond ],
    [ "AllergyIntolerance", "clinical-status", "active", "http://terminology.hl7.org/CodeSystem/allergyintolerance-clinical|active", :allergy ],
    [ "Observation", "category", "vital-signs", "http://terminology.hl7.org/CodeSystem/observation-category|vital-signs", :baseline ],
    [ "Observation", "code", "8867-4", "http://loinc.org|8867-4", :baseline ],
    [ "ServiceRequest", "category", "3457005", "http://snomed.info/sct|3457005", :referral ],
    [ "ServiceRequest", "code", "3457005", "http://snomed.info/sct|3457005", :referral ]
  ].freeze

  setup { setup_smart_auth }
  teardown { teardown_smart_auth }

  test "token parameters accept code and system|code; wrong system is empty" do
    ROWS.each do |type, param, plain, qualified, seed|
      send(:"seed_#{seed}")
      base = { patient: "1" }
      refute_empty ids(type, base.merge(param => plain))
      refute_empty ids(type, base.merge(param => qualified))
      assert_empty ids(type, base.merge(param => "http://example.org/other|#{plain}"))
    end
  end

  private

  def ids(type, params)
    get "#{ENGINE}/#{type}", params: params, headers: @headers
    assert_response :ok
    JSON.parse(response.body).fetch("entry", []).map { |e| e.dig("resource", "id") }
  end

  def seed_baseline; end

  def seed_med
    RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1, with: [
      { order_id: "1R;O", type: "OP", name: "X", status: "ACTIVE", stop_date: Date.new(2027, 12, 31), instructions: [], comments: [] }
    ])
  end

  def seed_cond
    RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [
      { ien: "11", status: "A", icd_code: "E11.9", description: "D", inactive_icd: false }
    ])
  end

  def seed_allergy
    RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, 1, with: {
      assessed: true, nka: false, allergies: [ { ien: "11", allergen: "PEN", severity: "m", signs: "X", altered: false } ]
    })
  end

  def seed_referral
    RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "11", status: "A", purpose: "Cardiology" } ])
  end
end
