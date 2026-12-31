# frozen_string_literal: true

require "test_helper"

class FhirTokenSearchRepeatedAndTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"

  setup { setup_smart_auth }

  teardown { teardown_smart_auth }

  def bundle_total(url)
    get url, headers: @headers
    assert_response :ok
    JSON.parse(response.body)["total"]
  end

  test "repeated status combines with AND" do
    RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1, with: [
      { order_id: "1R;O", type: "OP", name: "METFORMIN", status: "ACTIVE", stop_date: Date.new(2027, 12, 31),
        instructions: [], comments: [] }
    ])
    assert_equal 0, bundle_total("#{ENGINE}/MedicationRequest?patient=1&status=stopped&status=active")
    assert_equal 1, bundle_total("#{ENGINE}/MedicationRequest?patient=1&status=active&status=active")
  end

  test "repeated Observation category combines with AND" do
    assert_equal 0, bundle_total("#{ENGINE}/Observation?patient=1&category=laboratory&category=vital-signs")
  end

  test "array-style token parameter is refused" do
    get "#{ENGINE}/MedicationRequest", params: { patient: "1", "status[]" => "active" }, headers: @headers
    assert_response :bad_request
  end

  test "a malformed earlier repetition is refused" do
    get "#{ENGINE}/MedicationRequest?patient=1&status=&status=active", headers: @headers
    assert_response :bad_request
  end
end
