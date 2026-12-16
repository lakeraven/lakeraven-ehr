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
    end
  end
end
