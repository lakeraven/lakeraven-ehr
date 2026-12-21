# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ObservationsControllerTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      setup do
        setup_smart_auth
      end

      teardown do
        teardown_smart_auth
      end

      test "GET /Observation?patient=1 returns FHIR Bundle" do
        get "/lakeraven-ehr/Observation", params: { patient: "1" }, headers: @headers
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal "Bundle", body["resourceType"]
        assert_equal "searchset", body["type"]
      end

      test "search without patient param returns 400" do
        get "/lakeraven-ehr/Observation", headers: @headers
        assert_response :bad_request
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
      end

      test "entries have correct resourceType" do
        get "/lakeraven-ehr/Observation", params: { patient: "1" }, headers: @headers
        assert_response :ok
        body = JSON.parse(response.body)
        entries = body["entry"]
        assert entries.is_a?(Array) && entries.any?, "Observation bundle should include entries"
        entries.each do |entry|
          assert_equal "Observation", entry.dig("resource", "resourceType")
        end
      end

      # ORQQVI VITALS piece 1 is the V MEASUREMENT IEN (:measurement_ien since
      # rpms-rpc #188); a vital read from RPMS keeps it in its id.
      test "a vital read from RPMS carries its V MEASUREMENT IEN in its id" do
        get "/lakeraven-ehr/Observation", params: { patient: "1" }, headers: @headers
        assert_response :ok

        ids = JSON.parse(response.body)["entry"].map { |entry| entry.dig("resource", "id") }
        assert_includes ids, "1-8"
      end

      test "returns FHIR JSON content type" do
        get "/lakeraven-ehr/Observation", params: { patient: "1" }, headers: @headers
        assert_equal "application/fhir+json", response.media_type
      end

      test "accepts Patient/ prefix in patient param" do
        get "/lakeraven-ehr/Observation", params: { patient: "Patient/1" }, headers: @headers
        assert_response :ok
      end

      test "show returns 404 OperationOutcome" do
        get "/lakeraven-ehr/Observation/99999", headers: @headers
        assert_response :not_found
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        assert_equal "not-found", body["issue"].first["code"]
      end

      test "requires auth" do
        get "/lakeraven-ehr/Observation", params: { patient: "1" }
        assert_response :unauthorized
      end

      # #1027: stored measurement types and pulse oximetry, through the same search.
      test "search serves HC, BMIP, HCP, WLP and pulse oximetry with their codes and profiles" do
        taken = Time.new(2026, 10, 5, 9, 30)
        rows = [
          { type: "HC", value: "16.5", units: "in", date: taken, measurement_ien: 430, entered_in_error: false, date_source: :event },
          { type: "BMIP", value: "55", units: "%", date: taken, measurement_ien: 431, entered_in_error: false, date_source: :event },
          { type: "HCP", value: "60", units: "%", date: taken, measurement_ien: 432, entered_in_error: false, date_source: :event },
          { type: "WLP", value: "48", units: "%", date: taken, measurement_ien: 433, entered_in_error: false, date_source: :event }
        ]
        RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, 1,
                           with: [ { measurement_ien: 9, type: "O2", value: "98", recorded_date: taken } ])
        RpmsStandIn.answer(RpmsRpc::Measurement, :latest, 1, with: rows)

        get "/lakeraven-ehr/Observation", params: { patient: "1" }, headers: @headers
        assert_response :ok
        resources = JSON.parse(response.body)["entry"].map { |entry| entry["resource"] }
        core = "http://hl7.org/fhir/us/core/StructureDefinition"
        {
          "9843-4" => "us-core-head-circumference", "59576-9" => "us-core-pediatric-bmi-for-age",
          "8289-1" => "us-core-head-occipital-frontal-circumference-percentile",
          "77606-2" => "us-core-pediatric-weight-for-height", "2708-6" => "us-core-pulse-oximetry"
        }.each do |loinc, profile|
          found = resources.find { |r| r.dig("code", "coding").to_a.any? { |c| c["code"] == loinc } }
          assert found, "no Observation coded LOINC #{loinc}"
          assert_includes found.dig("meta", "profile"), "#{core}/#{profile}"
        end

        get "/lakeraven-ehr/Observation", params: { patient: "1", code: "http://loinc.org|59408-5" }, headers: @headers
        assert_response :ok
        found = JSON.parse(response.body)["entry"].to_a
        assert_equal 1, found.size, "code=59408-5 should find the pulse-oximetry Observation"
      end
    end
  end
end
