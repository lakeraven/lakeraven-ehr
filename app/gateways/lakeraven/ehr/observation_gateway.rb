# frozen_string_literal: true

require "rpms_rpc/api/vital"
require "rpms_rpc/api/measurement"

module Lakeraven
  module EHR
    # Vitals plus the stored measurement types ORQQVI VITALS never returns.
    # ORQQVI VITALS (FASTVIT^ORQQVI) asks only for T, P, R, BP, HT, WT, PN,
    # PO2, CVP, CG and BMI, so HC, BMIP, HCP and WLP come from BGOVMSR LAST.
    # RPMS stores the percentiles (read back live on
    # bcer-9.0-20261124-60d39b6-ydb-demo); the engine computes none.
    class ObservationGateway
      MEASUREMENT_TYPES = %w[HC BMIP HCP WLP].freeze

      def self.for_patient(dfn)
        RpmsRpc::Vital.for_patient(dfn.to_s).to_a + measurement_rows(dfn)
      end

      # Fail closed: only a listed type, stated not entered in error, with a date.
      def self.measurement_rows(dfn)
        rows = RpmsRpc::Measurement.latest(dfn, types: MEASUREMENT_TYPES)
        # rpms-rpc's fetch_many_or_nil maps both an empty reply and an error row
        # to nil, so lines! (which returns [] for the one and raises for the
        # other) tells them apart.
        if rows.nil?
          lines = RpmsRpc::DataMapper.latest_measurements.lines!(latest_input(dfn))
          if lines.present?
            raise RpmsRpc::Client::RpcError,
                  "BGOVMSR LAST: reply was not consistent between the two calls"
          end
          rows = []
        end
        Array(rows).select { |row| servable_measurement?(row) }.map do |row|
          { measurement_ien: row[:measurement_ien], type: row[:type], value: row[:value],
            units: row[:units], recorded_date: row[:date] }
        end
      end

      def self.latest_input(dfn)
        [ dfn.to_i, MEASUREMENT_TYPES.join(";"), "" ].join("^")
      end

      # :entered is the .07 save time, not when it was measured.
      def self.servable_measurement?(row)
        MEASUREMENT_TYPES.include?(row[:type]) && row[:entered_in_error] == false && row[:date].present? &&
          %i[event visit].include?(row[:date_source])
      end
      private_class_method :measurement_rows, :latest_input, :servable_measurement?
    end
  end
end
