# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class PatientSearchRaceEthnicityReadsTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper
      include BrokerStubbing

      RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"

      setup do
        setup_smart_auth
        @shared_dob = Date.new(1985, 3, 20)
        seed_matching_patients(
          [
            { dfn: 201, name: "ADAMS,ALICE", sex: "F", dob: @shared_dob, race: "WHITE" },
            { dfn: 202, name: "BAKER,BETTY", sex: "F", dob: @shared_dob, race: "ASIAN" },
            { dfn: 203, name: "CLARK,CAROL", sex: "F", dob: @shared_dob, race: "BLACK" }
          ]
        )
      end

      teardown do
        teardown_smart_auth
      end

      test "Patient search with gender birthdate sort and count one reads race ethnicity once for returned page only" do
        gateway_calls = []
        on_file = {
          races: [ profile_row("AMERICAN INDIAN OR ALASKA NATIVE", "1002-5", "SELF IDENTIFICATION", ien: 1) ],
          ethnicities: []
        }
        restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
          gateway_calls << dfn.to_i
          on_file
        end

        get "/lakeraven-ehr/Patient",
            params: {
              gender: "female",
              birthdate: @shared_dob.iso8601,
              _sort: "name",
              _count: 1
            },
            headers: @headers

        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal "Bundle", body["resourceType"]
        assert_equal 1, body["entry"].size, "exactly one patient on the page"

        resource = body.dig("entry", 0, "resource")
        race_ext = (resource["extension"] || []).find { |e| e["url"] == RACE_URL }
        refute_nil race_ext, "race extension present"
        omb = (race_ext["extension"] || []).select { |e| e["url"] == "ombCategory" }
        codes = omb.map { |e| e.dig("valueCoding", "code") }
        assert_includes codes, "1002-5", "returned patient carries on-file OMB race code"

        assert_equal 1, gateway_calls.size,
                     "race_ethnicity must run at most once for the serialized page patient, not for filter or sort (got #{gateway_calls.inspect})"
      ensure
        restore&.call
      end

      private

      def seed_matching_patients(patients)
        RpmsStandIn.answer(RpmsRpc::Patient, :search, with: patients.map { |p| { dfn: p[:dfn], name: p[:name] } })
        patients.each do |p|
          RpmsStandIn.answer(RpmsRpc::Patient, :find, p[:dfn], with: p.slice(:dfn, :name, :sex, :dob, :race))
        end
      end

      def profile_row(name, hl7_value, method_name, ien:)
        { ien: ien, name: name, method: 1, method_name: method_name, hl7_value: hl7_value }
      end
    end
  end
end
