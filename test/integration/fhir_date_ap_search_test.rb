# frozen_string_literal: true

require "test_helper"

class FhirDateApSearchTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup { setup_smart_auth(scopes: "system/*.*") }
  teardown { teardown_smart_auth }

  test "Procedure date=ap and metadata name ap" do
    RpmsStandIn.answer(RpmsRpc::Procedure, :for_patient, 1,
      with: [ { ien: "7001", name: "Visit", date: Date.new(2026, 3, 10), provider: "TEST,PROVIDER" } ])
    travel_to Time.zone.local(2026, 6, 15, 12) do
      get "/lakeraven-ehr/Procedure", params: { patient: "1", date: "ap2026-03-10" }, headers: @headers
      assert_response :ok
      assert_equal 1, JSON.parse(response.body)["total"]
    end
    get "/lakeraven-ehr/metadata"
    doc = JSON.parse(response.body).dig("rest", 0, "resource").find { |r| r["type"] == "Observation" }
                  .fetch("searchParam").find { |p| p["name"] == "date" }.fetch("documentation")
    assert_match(/\bap\b/, doc)
  end
end
