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
    end
  end
end
