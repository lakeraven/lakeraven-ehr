# frozen_string_literal: true

module Lakeraven
  module EHR
    # One vaccine lot as the lot stock screen and the VFC check read it (#1335),
    # after rpms_redux's VaccineLotInventory: the lot's funding source, expiry,
    # status and doses unused. An immutable value. Whatever is not known
    # (expiry, status, doses) is never read as "fine to give".
    VaccineLot = Data.define(:ien, :lot_number, :vaccine, :vaccine_code, :funding_source,
                             :doses_unused, :expiration_date, :active) do
      def initialize(lot_number:, vaccine:, vaccine_code:, funding_source:, doses_unused:, expiration_date:,
                     active:, ien: nil)
        super
      end

      # A lot in EligibilityGateway.list_lots' shape. The gateway carries no
      # doses unused (the pinned rpms-rpc does not read them), so they are nil
      # unless the hash has them.
      def self.from_gateway(lot)
        new(ien: lot[:ien], lot_number: lot[:lot_number], vaccine: lot[:vaccine], vaccine_code: lot[:vaccine_code],
            funding_source: lot[:funding_source], doses_unused: lot[:doses_unused],
            expiration_date: lot[:expiration_date], active: lot[:active])
      end

      def vfc? = funding_source == "VFC"

      def expiry_known? = expiration_date.is_a?(Date)

      # A lot is expired the day after its expiry date. No expiry date is not
      # "expired": see expiry_known?.
      def expired?(on:) = expiry_known? && expiration_date < on

      # Active, unexpired on the day, with a counted dose or more. Fails closed
      # on anything not known.
      def offerable?(on:)
        active == true && expiry_known? && !expired?(on: on) && doses_unused.is_a?(Integer) && doses_unused.positive?
      end

      # nil when the threshold or the doses are not known.
      def low_stock?(threshold)
        return unless threshold.is_a?(Integer) && doses_unused.is_a?(Integer)

        doses_unused <= threshold
      end
    end
  end
end
