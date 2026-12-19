# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1335: one vaccine lot as the lot stock screen and the VFC check read it.
    # The issue's four lots, WITH doses unused, judged on a fixed day. Whatever
    # is not known (expiry, status, doses) is never read as "fine to give".
    class VaccineLotTest < ActiveSupport::TestCase
      TODAY = Date.new(2026, 12, 13)

      def lot(**overrides)
        VaccineLot.new(**{ lot_number: "LOT-X1", vaccine: "MMR", vaccine_code: "03", funding_source: "VFC",
                           doses_unused: 40, expiration_date: Date.new(2027, 6, 30), active: true }.merge(overrides))
      end

      def lot_a1 = lot(lot_number: "LOT-A1")
      def lot_a2 = lot(lot_number: "LOT-A2", vaccine: "Tdap", vaccine_code: "115", funding_source: "NON-VFC",
                       doses_unused: 3, expiration_date: Date.new(2027, 3, 31))
      def lot_a3 = lot(lot_number: "LOT-A3", vaccine: "HepB", vaccine_code: "08", funding_source: "IHS/Tribal",
                       doses_unused: 12, expiration_date: Date.new(2026, 1, 31))
      def lot_a4 = lot(lot_number: "LOT-A4", vaccine: "Polio", vaccine_code: "10", funding_source: "VFC",
                       doses_unused: 0, expiration_date: Date.new(2027, 9, 30), active: false)

      test "a lot carries what it was built with, and ien is optional" do
        assert_equal [ "LOT-A2", "Tdap", "115", "NON-VFC", 3, Date.new(2027, 3, 31), true ],
          [ lot_a2.lot_number, lot_a2.vaccine, lot_a2.vaccine_code, lot_a2.funding_source,
            lot_a2.doses_unused, lot_a2.expiration_date, lot_a2.active ]
        assert_equal 7, lot(ien: 7).ien
      end

      test "only a lot whose funding source is VFC is a VFC lot" do
        assert lot_a1.vfc?
        refute lot_a2.vfc?
        refute lot(funding_source: nil).vfc?
      end

      test "a lot is expired the day after it expires, not on the day" do
        assert lot_a3.expired?(on: TODAY)
        refute lot_a1.expired?(on: TODAY)
        refute lot(expiration_date: TODAY).expired?(on: TODAY), "a lot that expires today is not expired today"
        assert lot(expiration_date: TODAY - 1).expired?(on: TODAY)
      end

      test "a lot with no expiry date is not called expired, and its expiry is not known" do
        no_expiry = lot(expiration_date: nil)

        assert_equal false, no_expiry.expired?(on: TODAY)
        refute no_expiry.expiry_known?
        assert lot_a1.expiry_known?
        refute lot(expiration_date: "2027-06-30").expiry_known?, "a string is not a date"
      end

      test "the issue's lots: the active, unexpired lots with doses are offerable; the expired and the inactive are not" do
        assert_equal true, lot_a1.offerable?(on: TODAY)
        assert_equal true, lot_a2.offerable?(on: TODAY)
        assert_equal false, lot_a3.offerable?(on: TODAY), "LOT-A3 expired 2026-01-31"
        assert_equal false, lot_a4.offerable?(on: TODAY), "LOT-A4 is inactive and has no doses"
      end

      test "a lot that expires today is offerable today" do
        assert_equal true, lot(expiration_date: TODAY).offerable?(on: TODAY)
      end

      test "a lot is not offerable when its expiry is missing or is not a date" do
        assert_equal false, lot(expiration_date: nil).offerable?(on: TODAY)
        assert_equal false, lot(expiration_date: "2027-06-30").offerable?(on: TODAY)
      end

      test "a lot is not offerable unless its status is exactly active" do
        assert_equal false, lot(active: false).offerable?(on: TODAY)
        assert_equal false, lot(active: nil).offerable?(on: TODAY), "no status on file"
        assert_equal false, lot(active: "yes").offerable?(on: TODAY)
        assert_equal false, lot(active: 1).offerable?(on: TODAY)
      end

      test "a lot is not offerable when its doses unused are unknown, none, or not a count" do
        assert_equal false, lot(doses_unused: nil).offerable?(on: TODAY), "doses unknown"
        assert_equal false, lot(doses_unused: 0).offerable?(on: TODAY)
        assert_equal false, lot(doses_unused: -1).offerable?(on: TODAY)
        assert_equal false, lot(doses_unused: "12").offerable?(on: TODAY)
      end

      test "low stock at a threshold of 5: 3 and 5 are flagged, 6 and 40 are not" do
        assert_equal true, lot_a2.low_stock?(5)
        assert_equal true, lot(doses_unused: 5).low_stock?(5)
        assert_equal false, lot(doses_unused: 6).low_stock?(5)
        assert_equal false, lot_a1.low_stock?(5)
      end

      test "an expired or inactive lot is still judged for low stock" do
        assert_equal false, lot_a3.low_stock?(5), "12 doses, though expired"
        assert_equal true, lot_a4.low_stock?(5), "0 doses, though inactive"
      end

      test "low stock is not judged when the threshold is not set" do
        assert_nil lot_a2.low_stock?(nil)
        assert_nil lot_a1.low_stock?(nil)
      end

      test "low stock is not judged when doses unused are unknown" do
        assert_nil lot(doses_unused: nil).low_stock?(5)
      end

      # The gateway's real shape (EligibilityGateway.list_lots): no doses key,
      # because the pinned rpms-rpc does not read DOSES UNUSED.
      test "from_gateway reads a list_lots hash; doses unused are unknown, so the lot is not offerable" do
        from = VaccineLot.from_gateway(ien: 10, lot_number: "LOT-A1", vaccine: "MMR", vaccine_code: "03",
                                       funding_source: "VFC", active: true, expiration_date: Date.new(2027, 6, 30))

        assert_equal [ 10, "LOT-A1", "MMR", "03", "VFC", true, Date.new(2027, 6, 30) ],
          [ from.ien, from.lot_number, from.vaccine, from.vaccine_code, from.funding_source, from.active, from.expiration_date ]
        assert_nil from.doses_unused
        assert_equal false, from.offerable?(on: TODAY)
        assert_nil from.low_stock?(5)
        assert from.vfc?
      end

      test "from_gateway carries doses unused when the hash has them" do
        from = VaccineLot.from_gateway(lot_number: "LOT-A1", vaccine: "MMR", vaccine_code: "03", funding_source: "VFC",
                                       active: true, expiration_date: Date.new(2027, 6, 30), doses_unused: 12)

        assert_equal 12, from.doses_unused
        assert_equal true, from.offerable?(on: TODAY)
      end
    end
  end
end
