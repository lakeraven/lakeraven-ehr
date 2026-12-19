# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1335: who may read vaccine lot stock: whoever may chart a visit
    # ("visit.chart"'s keys), and not a view-only charting user.
    class VaccineLotStockCapabilityTest < ActiveSupport::TestCase
      CAPABILITY = "immunization.lot_stock"

      test "the capability is in the table" do
        assert Capabilities::TABLE.key?(CAPABILITY), "#{CAPABILITY} is not a row of Capabilities::TABLE"
      end

      test "a provider or a charting coordinator reads lot stock" do
        assert Capabilities.allows?(%w[provider], CAPABILITY)
        assert Capabilities.allows?(%w[charting_coordinator], CAPABILITY)
      end

      test "the view-only charting key takes it away" do
        refute Capabilities.allows?(%w[provider charting_view_only], CAPABILITY)
      end

      test "a referral worker does not read lot stock" do
        refute Capabilities.allows?(%w[referrals_user], CAPABILITY)
      end

      test "it is ruled as visit.chart is" do
        assert_equal Capabilities::TABLE.fetch("visit.chart"), Capabilities::TABLE[CAPABILITY]
      end
    end
  end
end
