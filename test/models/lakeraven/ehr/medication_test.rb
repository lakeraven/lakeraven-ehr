# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Medication is the RxNorm-coded drug a MedicationRequest references (#1023).
    # Built only from RPMS profile rows that hold a numeric RxNorm code.
    class MedicationTest < ActiveSupport::TestCase
      RXNORM = "http://www.nlm.nih.gov/research/umls/rxnorm"

      setup do
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install!
      end

      teardown { RpmsRpc.configure { |c| c.client = @original_client } }

      def answer_profile(*rows)
        full = rows.map { |row| { type: "OP", status: "ACTIVE", ndc: nil, instructions: [], comments: [] }.merge(row) }
        RpmsStandIn.answer(RpmsRpc::Medication, :profile, "1", with: full)
        # A Medication exists only for an order on the patient's active list,
        # so every profile row's order is also answered as active.
        answer_active(*rows.map { |row| row[:order_id] })
      end

      def answer_active(*order_ids)
        active = order_ids.compact.map do |id|
          { order_id: id, type: "OP", name: "Drug #{id}", status: "ACTIVE", stop_date: nil, instructions: [], comments: [] }
        end
        RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, "1", with: active)
      end

      test "the gateway reads the medication profile for the patient" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" })

        rows = MedicationRequestGateway.profile_for_patient(1)

        assert_equal "2R;O", rows.first[:order_id]
        assert_equal "861007", rows.first[:rxnorm]
      end

      test "for_patient builds one Medication per profile row with an RxNorm code" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" },
                       { order_id: "3R;O", name: "Atorvastatin 20mg", rxnorm: "617310" })

        medications = Medication.for_patient(1)

        assert_equal %w[2R;O 3R;O], medications.map(&:order_id)
        assert_equal %w[861007 617310], medications.map(&:rxnorm_code)
        assert_equal [ "Metformin 500mg", "Atorvastatin 20mg" ], medications.map(&:name)
        assert(medications.all? { |m| m.is_a?(Medication) })
      end

      test "ien is the FHIR id of the order id" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" })

        assert_equal "2R-O", Medication.for_patient(1).first.ien
        assert_equal MedicationRequest.fhir_id("2R;O"), Medication.for_patient(1).first.ien
      end

      test "rows without a numeric RxNorm code give no Medication" do
        [ nil, "", "   ", "N/A", "123abc", "12 34", "-5", "86.1" ].each do |bad|
          answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: bad })

          assert_empty Medication.for_patient(1), "rxnorm #{bad.inspect} must not become a Medication"
        end
      end

      test "a code padded with whitespace is accepted and stripped" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: " 861007 " })

        medications = Medication.for_patient(1)

        assert_equal [ "861007" ], medications.map(&:rxnorm_code)
      end

      test "rows missing an order id or a name give no Medication" do
        answer_profile({ order_id: nil, name: "Metformin 500mg", rxnorm: "861007" },
                       { order_id: "2R;O", name: "", rxnorm: "861007" },
                       { order_id: "", name: "Metformin 500mg", rxnorm: "861007" },
                       { order_id: "3R;O", name: nil, rxnorm: "861007" })

        assert_empty Medication.for_patient(1)
      end

      test "only coded rows survive among mixed rows" do
        answer_profile({ order_id: "1R;O", name: "Lisinopril 10mg", rxnorm: nil },
                       { order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" })

        assert_equal [ "2R;O" ], Medication.for_patient(1).map(&:order_id)
      end

      test "to_fhir is a Medication with an RxNorm code, the drug name as text and no display" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" })

        fhir = Medication.for_patient(1).first.to_fhir

        assert_equal(
          { resourceType: "Medication", id: "2R-O",
            code: { coding: [ { system: RXNORM, code: "861007" } ], text: "Metformin 500mg" } },
          fhir
        )
        refute fhir.dig(:code, :coding, 0).key?(:display), "the RPMS drug name is not the RxNorm display"
      end

      # -- round 2: conflicts, code shape, active list, failure policy ----------

      test "two profile rows for one order that disagree on the code give no Medication, whatever the order" do
        a = { order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" }
        b = { order_id: "2R;O", name: "Metformin 500mg", rxnorm: "999999" }
        [ [ a, b ], [ b, a ] ].each do |rows|
          answer_profile(*rows)

          assert_empty Medication.for_patient(1), "conflicting codes for one order must give no Medication"
        end
      end

      test "two profile rows for one order that disagree on the name give no Medication, whatever the order" do
        a = { order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" }
        b = { order_id: "2R;O", name: "Metformin 850mg", rxnorm: "861007" }
        [ [ a, b ], [ b, a ] ].each do |rows|
          answer_profile(*rows)

          assert_empty Medication.for_patient(1), "conflicting names for one order must give no Medication"
        end
      end

      test "a conflict on one order leaves the other orders' Medications" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" },
                       { order_id: "2R;O", name: "Metformin 500mg", rxnorm: "999999" },
                       { order_id: "3R;O", name: "Atorvastatin 20mg", rxnorm: "617310" })

        assert_equal [ "3R;O" ], Medication.for_patient(1).map(&:order_id)
      end

      test "identical duplicate profile rows collapse to one Medication" do
        row = { order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" }
        answer_profile(row, row.dup)

        assert_equal [ "2R;O" ], Medication.for_patient(1).map(&:order_id)
      end

      test "a code with a leading zero or no positive value gives no Medication" do
        %w[0 00 000 0861007 007].each do |bad|
          answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: bad })

          assert_empty Medication.for_patient(1), "rxnorm #{bad.inspect} must not become a Medication"
        end
      end

      test "a positive integer code is accepted" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "10" })

        assert_equal %w[10], Medication.for_patient(1).map(&:rxnorm_code)
      end

      test "a profile row for an order not on the active list gives no Medication" do
        answer_profile({ order_id: "2R;O", name: "Metformin 500mg", rxnorm: "861007" },
                       { order_id: "77R;O", name: "Discontinued 5mg", rxnorm: "123456" })
        answer_active("2R;O")

        assert_equal [ "2R;O" ], Medication.for_patient(1).map(&:order_id)
      end

      test "a profile that raises an RPC error is not swallowed" do
        RpmsStandIn.answer(RpmsRpc::Medication, :profile, "1") { |*| raise RpmsRpc::Client::RpcError, "GETRXS failed" }

        assert_raises(RpmsRpc::Client::RpcError) { Medication.for_patient(1) }
      end
    end
  end
end
