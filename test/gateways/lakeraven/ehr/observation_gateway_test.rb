# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1027: the measurement types RPMS stores (HC, BMIP, HCP, WLP) are served
    # through the vitals read. Fail closed; the engine computes no percentile.
    class ObservationGatewayTest < ActiveSupport::TestCase
      DFN = 1
      TYPES = %w[HC BMIP HCP WLP].freeze
      WHEN = Time.new(2026, 10, 5, 9, 30)

      setup { RpmsStandIn.install! }
      teardown { RpmsStandIn.install_baseline! }

      def measurement(type, value, units, **over)
        { type: type, value: value, units: units, date: WHEN, measurement_ien: 430, visit_ien: 7,
          entered_in_error: false, date_source: :event }.merge(over)
      end

      INP = "#{DFN}^HC;BMIP;HCP;WLP^"

      def answer(vitals: [], measurements: [], lines: [])
        RpmsStandIn.answer(RpmsRpc::DataMapper.latest_measurements, :lines!, INP, with: lines)
        RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, DFN, with: vitals)
        RpmsStandIn.answer(RpmsRpc::Measurement, :latest, DFN, with: measurements)
      end

      test "serves the vitals plus the stored measurement rows in the vital-hash shape" do
        vital = { measurement_ien: 9, type: "O2", value: "98", recorded_date: WHEN }
        answer(vitals: [ vital ], measurements: [ measurement("HC", "16.5", "in") ])

        rows = ObservationGateway.for_patient(DFN)

        assert_includes rows, vital
        hc = rows.find { |row| row[:type] == "HC" }
        assert_not_nil hc, "HC measurement row is not served"
        assert_equal({ measurement_ien: 430, type: "HC", value: "16.5", units: "in", recorded_date: WHEN },
                     hc.slice(:measurement_ien, :type, :value, :units, :recorded_date))
      end

      test "asks Measurement.latest for HC BMIP HCP WLP" do
        answer
        ObservationGateway.for_patient(DFN)

        call = RpmsStandIn.calls(RpmsRpc::Measurement, :latest).last
        assert_not_nil call, "Measurement.latest was not read"
        assert_equal TYPES.sort, Array(call[:kwargs][:types]).sort
      end

      test "does not serve a row entered in error, or one not stated false" do
        answer(measurements: [ measurement("HC", "16.5", "in", entered_in_error: true),
                               measurement("BMIP", "55", "%", entered_in_error: nil),
                               measurement("HCP", "60", "%") ])

        assert_equal [ "HCP" ], ObservationGateway.for_patient(DFN).map { |row| row[:type] }
      end

      test "does not serve a row with no date" do
        answer(measurements: [ measurement("WLP", "48", "%", date: nil) ])

        assert_empty ObservationGateway.for_patient(DFN)
      end

      test "does not serve a type other than the four" do
        answer(measurements: [ measurement("XX", "1", "u"), measurement("WLP", "48", "%") ])

        assert_equal [ "WLP" ], ObservationGateway.for_patient(DFN).map { |row| row[:type] }
      end

      test "an empty measurement reply (nil) serves the vitals alone" do
        vital = { measurement_ien: 9, type: "O2", value: "98", recorded_date: WHEN }
        answer(vitals: [ vital ], measurements: nil, lines: [])

        assert_equal [ vital ], ObservationGateway.for_patient(DFN)
        call = RpmsStandIn.calls(RpmsRpc::DataMapper.latest_measurements, :lines!).last
        assert_not_nil call, "lines! was not asked to tell empty from error"
        assert_equal [ INP ], call[:args]
      end

      test "a nil latest with an error row (lines! raises) fails closed" do
        RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, DFN, with: [])
        RpmsStandIn.answer(RpmsRpc::Measurement, :latest, DFN, with: nil)
        RpmsStandIn.answer(RpmsRpc::DataMapper.latest_measurements, :lines!, INP) do
          raise RpmsRpc::Client::RpcError, "-1^refused"
        end

        assert_raises(RpmsRpc::Client::RpcError) { ObservationGateway.for_patient(DFN) }
      end

      test "a nil latest then data lines from lines! raises RpcError rather than serving them" do
        RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, DFN, with: [])
        RpmsStandIn.answer(RpmsRpc::Measurement, :latest, DFN, with: nil)
        RpmsStandIn.answer(RpmsRpc::DataMapper.latest_measurements, :lines!, INP,
                           with: [ "HC^16.5^12/21/2026@02:26^430^7^0" ])

        assert_raises(RpmsRpc::Client::RpcError) { ObservationGateway.for_patient(DFN) }
      end

      test "lines! is not asked when latest returns rows" do
        answer(measurements: [ measurement("HC", "16.5", "in") ])
        ObservationGateway.for_patient(DFN)

        assert_empty RpmsStandIn.calls(RpmsRpc::DataMapper.latest_measurements, :lines!)
      end

      test "does not serve a row dated by TIME ENTERED, or one with no date source" do
        answer(measurements: [ measurement("HC", "16.5", "in", date_source: :entered),
                               measurement("BMIP", "55", "%", date_source: nil),
                               measurement("HCP", "60", "%", date_source: :event) ])

        assert_equal [ "HCP" ], ObservationGateway.for_patient(DFN).map { |row| row[:type] }
      end

      test "serves a row dated by its visit" do
        answer(measurements: [ measurement("WLP", "48", "%", date_source: :visit) ])

        assert_equal [ "WLP" ], ObservationGateway.for_patient(DFN).map { |row| row[:type] }
      end

      test "a vitals read that raises is not swallowed" do
        RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, DFN) { raise RpmsRpc::Client::RpcError, "refused" }
        RpmsStandIn.answer(RpmsRpc::Measurement, :latest, DFN, with: [])

        assert_raises(RpmsRpc::Client::RpcError) { ObservationGateway.for_patient(DFN) }
      end
    end
  end
end
