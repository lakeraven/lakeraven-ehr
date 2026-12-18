# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/allergy_write_test_helper"

# RPMS files severity and reaction date only for an observed reaction
# (GMRAGUI1 line 133). The gateway refuses either on any other entry before
# the save RPC, so no caller can have them dropped silently (#1303).
module Lakeraven
  module EHR
    class AllergyIntoleranceGatewayObservedOnlyTest < ActiveSupport::TestCase
      include AllergyWriteTestHelper

      DFN = "3"

      def add(attrs)
        fake = FakeAllergyRpc.new(save_returns: { success: true, note_ien: 1 })
        result = with_fake_allergy_rpc(fake) do
          AllergyIntoleranceGateway.add(DFN, attrs, clinician_duz: DUZ)
        end
        [ result, fake ]
      end

      test "an observed entry with severity and reaction date is saved" do
        result, fake = add(valid_synthetic_allergy_attrs)

        assert gateway_success?(result)
        assert_equal 1, fake.save_calls.length
      end

      {
        "historical" => "h",
        "blank" => "",
        "an unknown value" => "O"
      }.each do |label, choice|
        test "a severity on #{label} observed_or_historical is refused before the save" do
          attrs = valid_synthetic_allergy_attrs.except(:reaction_date).merge(observed_or_historical: choice)
          result, fake = add(attrs)

          assert_equal({ success: false, error: :observed_only }, result)
          assert_empty fake.save_calls
        end
      end

      test "a reaction date with no observed_or_historical (string keys) is refused before the save" do
        attrs = valid_synthetic_allergy_attrs.except(:severity, :observed_or_historical).transform_keys(&:to_s)
        result, fake = add(attrs)

        assert_equal({ success: false, error: :observed_only }, result)
        assert_empty fake.save_calls
      end

      test "a historical entry with no severity or reaction date is saved" do
        attrs = valid_synthetic_allergy_attrs.except(:severity).merge(observed_or_historical: "h", reaction_date: "")
        result, fake = add(attrs)

        assert gateway_success?(result)
        assert_equal 1, fake.save_calls.length
      end
    end
  end
end
