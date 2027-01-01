# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # One test result of a released lab specimen (#1337). The flag is RPMS's
    # own: the label names the ones RPMS defines and shows any other as it
    # came, never hiding a flag and never inventing one.
    class LabResultTest < ActiveSupport::TestCase
      def result(flag)
        LabResult.new(name: "GLUCOSE", value: "182", units: "mg/dL", reference_range: "70-110", flag: flag, loinc: "2345-7")
      end

      test "the readers answer what the result was built with" do
        r = result("H")

        assert_equal "GLUCOSE", r.name
        assert_equal "182", r.value
        assert_equal "mg/dL", r.units
        assert_equal "70-110", r.reference_range
        assert_equal "H", r.flag
        assert_equal "2345-7", r.loinc
      end

      test "an absent unit, range and LOINC stay absent" do
        r = LabResult.new(name: "GLUCOSE", value: "182")

        assert_nil r.units
        assert_nil r.reference_range
        assert_nil r.loinc
        assert_nil r.flag
      end

      test "H is High and abnormal" do
        assert_equal "High", result("H").flag_label
        assert result("H").abnormal?
      end

      test "L is Low and abnormal" do
        assert_equal "Low", result("L").flag_label
        assert result("L").abnormal?
      end

      test "H* is Critical high and abnormal" do
        assert_equal "Critical high", result("H*").flag_label
        assert result("H*").abnormal?
      end

      test "L* is Critical low and abnormal" do
        assert_equal "Critical low", result("L*").flag_label
        assert result("L*").abnormal?
      end

      test "no flag has no label and is not abnormal" do
        assert_nil result(nil).flag_label
        refute result(nil).abnormal?
      end

      test "an empty flag has no label and is not abnormal" do
        assert_nil result("").flag_label
        refute result("").abnormal?
      end

      test "an unknown flag is shown as it came, and is abnormal" do
        assert_equal "A", result("A").flag_label
        assert result("A").abnormal?
      end
      # --- read back from the Observation the egress filter returned ---

      def observation(value, units: "mg/dL")
        LabResult.new(name: "GLUCOSE", value: value, units: units)
                 .to_fhir_observation(id: "lab-1", dfn: "1", collected_at: nil, released_at: nil)
                 .deep_stringify_keys
      end

      def read_back(resource) = LabResult.from_fhir_observation(resource)

      test "a rendered-value text that disagrees with the filtered value is not shown; the filtered value is" do
        resource = observation("182")
        resource["valueQuantity"]["value"] = 99

        assert_equal "99", read_back(resource).value
        assert_equal "mg/dL", read_back(resource).units
      end

      test "a filtered decimal value with stale text is written out without an exponent" do
        resource = observation("182")
        resource["valueQuantity"]["value"] = 0.00001

        assert_equal "0.00001", read_back(resource).value
      end

      test "rendered-value text that is not a plain number is not shown" do
        resource = observation("99")
        resource["valueQuantity"]["_value"]["extension"].first["valueString"] = "99 (was 182)"

        assert_equal "99", read_back(resource).value
      end

      test "rendered-value text equal to the value is shown as RPMS recorded it" do
        resource = observation("1.50")

        assert_equal 1.5, resource.dig("valueQuantity", "value")
        assert_equal "1.50", read_back(resource).value
      end

      test "a value that round-trips unfiltered reads back as recorded" do
        %w[182 4.1 -2 .5 0.00001 1.50].each do |value|
          assert_equal value, read_back(observation(value)).value, value
        end
      end

      test "a text value the filter removed reads back with no value and no units" do
        resource = observation("POS", units: "mIU/mL")
        assert_equal "POS", resource["valueString"]
        assert_equal "mIU/mL", read_back(resource).units, "units ride with the text value"

        resource.delete("valueString")

        assert_nil read_back(resource).value
        assert_nil read_back(resource).units
      end

      test "a number too large for a finite Float is carried as its exact text" do
        huge = "#{'9' * 400}.5"
        resource = observation(huge)

        refute resource.key?("valueQuantity"), "no Infinity valueQuantity"
        assert_equal huge, resource["valueString"]
        assert_equal huge, read_back(resource).value
        assert_equal "mg/dL", read_back(resource).units
      end

      test "a decimal no Float carries exactly is carried as its exact text" do
        precise = "1.23456789012345678901"
        resource = observation(precise)

        refute resource.key?("valueQuantity")
        assert_equal precise, read_back(resource).value
      end
    end
  end
end
