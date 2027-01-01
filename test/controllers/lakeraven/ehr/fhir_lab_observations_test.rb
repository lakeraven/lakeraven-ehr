# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # US Core 6.1.0 laboratory Observations via FHIR Observation search/read (#1025).
    class FhirLabObservationsTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      LAB_PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-observation-lab"
      VITAL_PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-vital-signs"
      CAT_SYSTEM = "http://terminology.hl7.org/CodeSystem/observation-category"
      ABSENT_SYSTEM = "http://terminology.hl7.org/CodeSystem/data-absent-reason"

      def self.row(collected:, tests:, released: true, specimen: "SERUM", accession: nil)
        { area: "CH", collected_at: collected, specimen_ien: 72, specimen: specimen, accession: accession,
          tests: tests.map(&:dup), text: [], released_at: released ? collected + 6.hours : nil,
          status: released ? :final : :pending }
      end

      def row(...) = self.class.row(...)

      GLUCOSE = { name: "GLUCOSE", value: "90", units: "mg/dL", range: "70-110", loinc: "2345-7" }.freeze
      SERUM = row(collected: Time.new(2026, 10, 1, 8, 30), tests: [ GLUCOSE ])
      OLD = row(collected: Time.new(1985, 6, 3, 9, 0), specimen: "PLASMA", accession: "CH 0603 1",
                tests: [ GLUCOSE.merge(value: "100") ])

      setup do
        setup_smart_auth
        @rows = [ SERUM, OLD ]
        answer_labs(@rows)
      end

      teardown { teardown_smart_auth }

      def answer_labs(rows)
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) do |_dfn, from:, to: Date.today|
          rows.select { |r| r[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
        end
      end

      def parse = JSON.parse(response.body)

      def lab_obs(**params)
        params = { patient: "1", category: "laboratory" } if params.empty?
        get "/lakeraven-ehr/Observation", params: params, headers: @headers
        assert_response :ok, response.body
        parse.fetch("entry", []).reject { |e| e.dig("search", "mode") == "outcome" }.map { |e| e["resource"] }
      end

      def lab_category?(obs)
        obs["category"].to_a.any? do |cat|
          cat["coding"].to_a.any? { |c| c["system"] == CAT_SYSTEM && c["code"] == "laboratory" }
        end
      end

      test "category=laboratory serves released results as US Core lab Observations" do
        obs = lab_obs
        assert_operator obs.size, :>=, 2, "expected lab Observations from released specimens"
        obs.each do |r|
          assert_match(/\A1-/, r["id"])
          assert_equal "final", r["status"]
          assert_equal "Patient/1", r.dig("subject", "reference")
          assert lab_category?(r)
          assert_includes r.dig("meta", "profile").to_a, LAB_PROFILE
        end
        glucose = obs.find { |r| r.dig("code", "coding")&.any? { |c| c["code"] == "2345-7" } }
        assert glucose, "LOINC 2345-7"
        assert_equal "http://loinc.org", glucose.dig("code", "coding", 0, "system")
      end

      test "history is not limited to a recent window" do
        assert_includes lab_obs.map { |r| r.dig("code", "text") }, "GLUCOSE"
        calls = RpmsStandIn.calls(RpmsRpc::Lab, :results)
        assert_predicate calls, :any?, "lab search should ask RPMS"
        from = calls.last[:kwargs][:from]
        assert_operator from.to_date, :<=, Date.new(1900, 1, 1)
      end

      test "patient+code and category+date filter laboratory Observations" do
        coded = lab_obs(patient: "1", category: "laboratory", code: "http://loinc.org|2345-7")
        assert_equal [ "2345-7", "2345-7" ], coded.map { |r| r.dig("code", "coding", 0, "code") }
        assert_empty lab_obs(patient: "1", category: "laboratory", code: "http://loinc.org|718-7")
        oct = lab_obs(patient: "1", category: "laboratory", date: "2026-10-01")
        assert_equal 1, oct.size
        assert_equal Time.new(2026, 10, 1, 8, 30).iso8601, oct.first["effectiveDateTime"]
      end

      test "read returns the Observation a search served and ids stay stable" do
        before = lab_obs.find { |r| r.dig("code", "text") == "GLUCOSE" }
        assert before, "expected a GLUCOSE lab Observation from search"
        get "/lakeraven-ehr/Observation/#{before['id']}", headers: @headers
        assert_response :ok
        assert_equal before, parse
        answer_labs([ row(collected: Time.new(2026, 12, 1, 8, 0), tests: [ GLUCOSE.merge(name: "CSF GLUCOSE") ]) ] + @rows)
        after = lab_obs.find { |r| r["effectiveDateTime"] == before["effectiveDateTime"] &&
                                    r.dig("code", "text") == before.dig("code", "text") }
        assert_equal before["id"], after["id"]
      end

      test "unreleased specimens and placeholder pending/canc values are withheld" do
        answer_labs([ row(collected: Time.new(2026, 11, 20, 8, 0), released: false, tests: [ GLUCOSE ]),
                      row(collected: Time.new(2026, 11, 2, 8, 0), tests: [
                        GLUCOSE, { name: "TROPONIN", value: " pending ", loinc: "6598-7" },
                        { name: "CULTURE", value: " CANC ", loinc: nil }
                      ]) ])
        names = lab_obs.map { |r| r.dig("code", "text") }
        assert_equal [ "GLUCOSE" ], names
        refute lab_obs.any? { |r| r["status"] != "final" }
      end

      test "released test with no value carries dataAbsentReason unknown and no value" do
        answer_labs([ row(collected: Time.new(2026, 9, 1, 8, 0), tests: [ { name: "A1C", value: nil, loinc: "4548-4" } ]) ])
        a1c = lab_obs.sole
        absent = a1c.dig("dataAbsentReason", "coding")&.find { |c| c["system"] == ABSENT_SYSTEM }
        assert_equal "unknown", absent&.dig("code")
        refute a1c.key?("valueQuantity")
        refute a1c.key?("valueString")
      end

      test "lab RPMS error fails closed with OperationOutcome, not vitals-only bundle" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) { |*, **| raise ::RpmsRpc::Client::RpcError, "ORWLRR failed" }
        get "/lakeraven-ehr/Observation", params: { patient: "1" }, headers: @headers
        assert_response :service_unavailable
        assert_equal "OperationOutcome", parse["resourceType"]
        refute_includes response.body, '"mode":"match"'
      end

      test "category=vital-signs does not ask RPMS for lab results" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) { |*, **| raise "lab must not be called" }
        get "/lakeraven-ehr/Observation", params: { patient: "1", category: "vital-signs" }, headers: @headers
        assert_response :ok
        assert_empty RpmsStandIn.calls(RpmsRpc::Lab, :results)
      end

      test "a patient-bound token for another patient is refused and RPMS lab is not asked" do
        setup_smart_auth(scopes: "patient/Observation.read")
        token = Doorkeeper::AccessToken.create!(application: @oauth_app, scopes: "patient/Observation.read",
                                                expires_in: 3600, resource_owner_id: "2")
        headers = { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
        get "/lakeraven-ehr/Observation", params: { patient: "1", category: "laboratory" }, headers: headers
        assert_response :forbidden
        assert_empty RpmsStandIn.calls(RpmsRpc::Lab, :results)
      end

      test "metadata declares us-core-observation-lab alongside vital-signs" do
        get "/lakeraven-ehr/metadata"
        profiles = parse.dig("rest", 0, "resource").find { |r| r["type"] == "Observation" }.fetch("supportedProfile")
        assert_includes profiles, LAB_PROFILE
        assert_includes profiles, VITAL_PROFILE
      end
    end
  end
end
