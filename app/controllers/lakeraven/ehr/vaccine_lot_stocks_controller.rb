# frozen_string_literal: true

module Lakeraven
  module EHR
    # The facility's vaccine lot stock by funding source, read only (#1335).
    # Lots are read from RPMS (IMMUNIZATION LOT). Expired and inactive lots are
    # marked, and no lot is shown as available that the screen cannot vouch
    # for. A backend without the IHS Immunization package says the feature is
    # unavailable (#647).
    class VaccineLotStocksController < WebController
      THRESHOLD_KEY = :vaccine_lot_low_stock_threshold
      NOT_RECORDED = "not recorded"

      # Throttled like every credentialed route (#498).
      rate_limit only: :index

      before_action :require_ihs_immunization!
      before_action :require_authentication
      before_action -> { require_capability!("immunization.lot_stock") }

      # GET /immunizations/lots
      def index
        @today = Date.current
        @threshold = low_stock_threshold
        lots = read_lots
        @unread = lots.nil?
        @lots_by_funding = group_by_funding(lots) unless @unread
      end

      private

      def require_ihs_immunization!
        return if BackendRegistry.current.provides?(:ihs_immunization)

        note_audit_denial("browser access refused: backend lacks ihs_immunization")
        render plain: "Vaccine lot stock is not available on this backend.", status: :not_found
      end

      # The configured low-stock threshold when it is a non-negative Integer,
      # else nil: anything else is treated as not set.
      def low_stock_threshold
        options = Rails.application.config.x.lakeraven_ehr
        return unless options.is_a?(Hash)

        value = options.key?(THRESHOLD_KEY) ? options[THRESHOLD_KEY] : options[THRESHOLD_KEY.to_s]
        value if value.is_a?(Integer) && !value.negative?
      end

      # The lots, or nil when RPMS does not answer: a failed read is said so,
      # never shown as no lots.
      def read_lots
        EligibilityGateway.list_lots.map { |lot| VaccineLot.from_gateway(lot) }
      rescue ::RpmsRpc::Error, IOError, SystemCallError => e
        Rails.logger.error("[vaccine_lot_stock] list_lots raised #{e.class}")
        @refusal = e.message if e.is_a?(::RpmsRpc::Client::RpcRefusedError)
        nil
      end

      def group_by_funding(lots)
        lots.group_by { |lot| lot.funding_source.presence || NOT_RECORDED }
            .sort_by { |funding, _| funding }
            .to_h
            .transform_values { |group| group.sort_by { |lot| lot.lot_number.to_s } }
      end
    end
  end
end
