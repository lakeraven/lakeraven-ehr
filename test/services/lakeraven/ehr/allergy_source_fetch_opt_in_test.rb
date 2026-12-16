# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # The chart opts in. Every other caller, the banner included, must still
    # get an error source. A raise that is not in PASS_THROUGH stays a
    # classified failure even when the chart opts in.
    class AllergySourceFetchOptInTest < ActiveSupport::TestCase
      # Synthetic. Stands in for detail an exception message can carry.
      MARKER = "SECRET-BROKER-DETAIL"

      test "fetch re-raises each pass-through error when the caller opts in" do
        RpmsReadFailure::PASS_THROUGH.each do |error_class|
          error = assert_raises(error_class) do
            AllergySource.fetch(log_label: "[chart]", reraise_pass_through: true) do
              raise error_class, MARKER
            end
          end

          assert_equal MARKER, error.message
        end
      end

      test "fetch answers an error source for a pass-through error without the opt-in" do
        RpmsReadFailure::PASS_THROUGH.each do |error_class|
          source = nil

          assert_nothing_raised do
            source = AllergySource.fetch(log_label: "[x]") { raise error_class, MARKER }
          end

          assert_kind_of AllergySource, source
          assert_equal :error, source.status
          assert_equal RpmsReadFailure::FAILED, source.failure.cause
          assert_empty source.records
          refute source.ok?
        end
      end

      test "fetch classifies a non-pass-through error as a failure when the caller opts in" do
        source = AllergySource.fetch(log_label: "[chart]", reraise_pass_through: true) do
          raise RpmsRpc::Client::RpcRefusedError, MARKER
        end

        assert_kind_of AllergySource, source
        assert_equal :error, source.status
        assert_equal RpmsReadFailure::REFUSED, source.failure.cause
        assert_equal "You are not permitted to view allergies on this RPMS server.", source.failure.html_message
        refute_includes source.failure.html_message, MARKER
      end
    end
  end
end
