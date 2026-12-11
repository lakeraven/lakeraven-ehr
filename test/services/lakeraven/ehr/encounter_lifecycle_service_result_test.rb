# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class EncounterLifecycleServiceResultTest < ActiveSupport::TestCase
      setup do
        @dfn = 26664
        @visit_ien = 2090061
        @encounter = {
          visit_ien: @visit_ien, patient_dfn: @dfn,
          location: "PS CLINICS", location_ien: 44, provider: "SAND,ASH", status: "A",
          missing_components: [
            { component: "POV", message: "Visit has no note" },
            { component: "E&M", message: "Visit has no note" }
          ]
        }
        @brief = { name: "TESTPATIENT,FIRST", dob: Date.new(1986, 7, 1), sex: "F", mrn: "120305",
                   age: 39, allergy_flag: true, ad_flag: false, primary_provider: "PROVIDER,DEFAULT" }
        @vitals = [ { type: "TMP", value: 98 }, { type: "BP", value: "120/80" } ]
        @problems = [ { ien: 1, description: "Hypertension", icd_code: "I10" } ]
        @allergies = [ { allergen: "PENICILLIN", reaction: "Hives", severity: "Severe" } ]
        @reminders = [ { id: 1, name: "Annual physical due", status: :due } ]

        @enc_gw = FakeGateway.new(:open, @encounter)
        @pt_gw  = FakeGateway.new(:brief_header, @brief)
        @obs_gw = FakeGateway.new(:for_patient, @vitals)
        @cond_gw = FakeGateway.new(:for_patient, @problems)
        @allerg_gw = FakeGateway.new(:for_patient, @allergies)
        @rem_gw = FakeGateway.new(:applicable, @reminders)
      end

      def build_service(requester: nil, **overrides)
        gateways = {
          encounter_gateway: @enc_gw, patient_gateway: @pt_gw,
          observation_gateway: @obs_gw, condition_gateway: @cond_gw,
          allergy_gateway: @allerg_gw, reminders_gateway: @rem_gw
        }.merge(overrides)
        EncounterLifecycleService.new(@dfn, @visit_ien, requester: requester, **gateways)
      end

      test "open success returns Lakeraven::EHR::Result with hydrated payload" do
        result = build_service.open

        assert_instance_of Result, result
        assert_predicate result, :success?
        refute_predicate result, :failure?
        assert_nil result.error

        payload = result.payload
        %i[
          encounter brief_header vitals problems allergies reminders reminders_status
        ].each { |key| assert payload.key?(key), "expected payload to include #{key}" }
        assert_equal @encounter, payload[:encounter]
      end

      test "open returns invalid_input when dfn is nil" do
        result = EncounterLifecycleService.new(nil, @visit_ien).open

        assert_instance_of Result, result
        assert_predicate result, :failure?
        assert_equal :invalid_input, result.error
        assert_nil result.payload
      end

      test "open returns invalid_input when visit_ien is nil" do
        result = EncounterLifecycleService.new(@dfn, nil).open

        assert_instance_of Result, result
        assert_predicate result, :failure?
        assert_equal :invalid_input, result.error
        assert_nil result.payload
      end

      test "open returns permission_denied when requester lacks view_patients" do
        requester = Object.new
        def requester.can?(_perm); false; end

        result = build_service(requester: requester).open

        assert_instance_of Result, result
        assert_predicate result, :failure?
        assert_equal :permission_denied, result.error
        assert_nil result.payload
      end

      test "open returns permission_denied when requester does not respond to can?" do
        result = build_service(requester: Object.new).open

        assert_instance_of Result, result
        assert_predicate result, :failure?
        assert_equal :permission_denied, result.error
        assert_nil result.payload
      end

      test "open returns not_found when encounter gateway returns nil" do
        nil_enc = FakeGateway.new(:open, nil)
        result = build_service(encounter_gateway: nil_enc).open

        assert_instance_of Result, result
        assert_predicate result, :failure?
        assert_equal :not_found, result.error
        assert_nil result.payload
      end

      test "open propagates gateway exceptions instead of returning a Result" do
        flaky = FakeGateway.new(:for_patient, ->(*) { raise RuntimeError, "rpc timeout" })

        error = assert_raises(RuntimeError) { build_service(observation_gateway: flaky).open }
        assert_equal "rpc timeout", error.message
      end

      test "service does not define its own nested Result struct" do
        refute EncounterLifecycleService.const_defined?(:Result, false)
      end
    end
  end
end
