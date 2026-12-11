# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class PatientSearchLanguagesReadsTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper
      include BrokerStubbing

      INTERPRETER_URL = "http://hl7.org/fhir/StructureDefinition/patient-interpreterRequired"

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

      test "Patient search with gender birthdate sort ascending and count one reads languages only for ADAMS" do
        gateway_calls = []
        restore = install_languages_recorder(gateway_calls)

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
        resource = body.dig("entry", 0, "resource")
        assert_equal "201", resource["id"], "name sort ascending returns ADAMS first"
        assert_communication_from_stub(resource)
        assert_equal [ 201 ], gateway_calls,
                     "languages must run only for the paged patient after sort (got #{gateway_calls.inspect})"
      ensure
        restore&.call
      end

      test "Patient search with gender birthdate sort descending and count one reads languages only for CLARK" do
        gateway_calls = []
        restore = install_languages_recorder(gateway_calls)

        get "/lakeraven-ehr/Patient",
            params: {
              gender: "female",
              birthdate: @shared_dob.iso8601,
              _sort: "-name",
              _count: 1
            },
            headers: @headers

        assert_response :ok
        body = JSON.parse(response.body)
        resource = body.dig("entry", 0, "resource")
        assert_equal "203", resource["id"], "name sort descending returns CLARK first"
        assert_communication_from_stub(resource)
        assert_equal [ 203 ], gateway_calls,
                     "languages must run only for CLARK on the descending page (got #{gateway_calls.inspect})"
      ensure
        restore&.call
      end

      test "Patient search without sort reads languages only for patients on the page" do
        gateway_calls = []
        restore = install_languages_recorder(gateway_calls)

        get "/lakeraven-ehr/Patient",
            params: {
              gender: "female",
              birthdate: @shared_dob.iso8601,
              _count: 2
            },
            headers: @headers

        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 3, body["total"]
        assert_equal 2, body["entry"].size
        returned_ids = body["entry"].map { |entry| entry.dig("resource", "id").to_i }
        assert_equal returned_ids, gateway_calls,
                     "unsorted page must read languages only for returned patients in order (got #{gateway_calls.inspect})"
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

      def lang(ien, name)
        { ien: ien, name: name }
      end

      def install_languages_recorder(gateway_calls)
        on_file = {
          date: "DEC 11,2026",
          primary: lang(990_201, "SAMPLELANG SEARCH"),
          preferred: nil,
          interpreter: "N",
          proficiency: nil,
          others: []
        }
        StubHelpers.install_singleton_method(PatientProfileGateway, :languages) do |dfn|
          gateway_calls << dfn.to_i
          on_file
        end
      end

      def assert_communication_from_stub(resource)
        communication = resource["communication"] || []
        refute_empty communication, "communication present"
        assert_equal "SAMPLELANG SEARCH", communication.first.dig("language", "text")
        interpreter_ext = (resource["extension"] || []).find { |e| e["url"] == INTERPRETER_URL }
        refute_nil interpreter_ext, "interpreter extension present"
        assert_equal false, interpreter_ext["valueBoolean"]
      end
    end
  end
end
