# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class PatientBannerLoaderRaceEthnicityTest < ActiveSupport::TestCase
      SYNTHETIC_DFN = 990_771

      test "banner load for found patient does not call PatientProfileGateway race_ethnicity" do
        gateway_calls = []
        on_file = {
          races: [
            { ien: 1, name: "WHITE", method: 1, method_name: "SELF IDENTIFICATION", hl7_value: "2106-3" }
          ],
          ethnicities: []
        }
        orig_find = Patient.method(:find_by_dfn)
        Patient.define_singleton_method(:find_by_dfn) do |dfn|
          return nil unless dfn.to_i == SYNTHETIC_DFN

          Patient.new(
            dfn: SYNTHETIC_DFN,
            name: "SYNTH,BANNER",
            sex: "F",
            dob: Date.new(1990, 1, 15),
            race: "WHITE"
          )
        end
        restore_gateway = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
          gateway_calls << dfn.to_i
          on_file
        end

        banner = PatientBannerLoader.new(
          dfn: SYNTHETIC_DFN,
          can_read: ->(scope) { scope == "Patient" },
          filter: ->(resource) { resource }
        ).load

        refute banner.empty?, "banner should be open for an identifiable patient"
        refute_nil banner.demographics, "patient identity should be shown"
        assert_equal "BANNER SYNTH", banner.demographics.name
        assert_equal SYNTHETIC_DFN.to_s, banner.demographics.mrn
        assert_empty gateway_calls,
                     "race_ethnicity must not run for banner egress serialization (got #{gateway_calls.inspect})"
      ensure
        restore_gateway&.call
        Patient.define_singleton_method(:find_by_dfn, orig_find)
      end
    end
  end
end
