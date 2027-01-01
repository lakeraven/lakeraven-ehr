# frozen_string_literal: true

require "test_helper"
require "rpms_rpc/api/problem"

module Lakeraven
  module EHR
    # #1305 amendment: every row keeps ORQQPL's own code under its own code
    # system, beside the ICD-10-CM :icd_code.
    class ConditionGatewaySourceCodeTest < ActiveSupport::TestCase
      ICD9 = "http://hl7.org/fhir/sid/icd-9-cm"
      ICD10 = "http://hl7.org/fhir/sid/icd-10-cm"

      def orqqpl_row(ien, icd_code: nil, inactive_icd: true)
        { ien: ien.to_s, icd_code: icd_code, description: "Synthetic problem #{ien}", status: "A", inactive_icd: inactive_icd }
      end

      def irow(ien, code) = { ien: ien, narrative: "x | ", icd_code: code, status: "CHRONIC" }

      def first_row(orqqpl, integrated = nil, &block)
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 4, with: orqqpl.map(&:dup))
        block ||= ->(*, **) { integrated.map(&:dup) }
        RpmsStandIn.answer(RpmsRpc::Problem, :integrated, &block)
        ConditionGateway.for_patient(4).first
      end

      def assert_source_keys(row)
        %i[source_icd_code source_icd_system icd_code_system].each do |key|
          assert row.key?(key), "row is missing #{key.inspect}: #{row.keys.inspect}"
        end
      end

      test "an ICD-9 ORQQPL code is kept beside the integrated ICD-10 code" do
        row = first_row([ orqqpl_row(4, icd_code: "250.00", inactive_icd: true) ], [ irow(4, "E11.9") ])

        assert_source_keys(row)
        assert_equal "E11.9", row[:icd_code]
        assert_equal ICD10, row[:icd_code_system]
        assert_equal "250.00", row[:source_icd_code]
        assert_equal ICD9, row[:source_icd_system]
      end

      test "a failed integrated read still keeps the ICD-9 ORQQPL code" do
        row = first_row([ orqqpl_row(4, icd_code: "401.9") ]) { |*, **| raise RpmsRpc::Client::RpcError, "synthetic" }

        assert_source_keys(row)
        assert_nil row[:icd_code]
        assert_nil row[:icd_code_system]
        assert_equal :unreadable, row[:icd_status]
        assert_equal "401.9", row[:source_icd_code]
        assert_equal ICD9, row[:source_icd_system]
      end

      test "an ICD-9 V code is never labelled ICD-10-CM" do
        row = first_row([ orqqpl_row(4, icd_code: "V58.67", inactive_icd: false) ], [ irow(4, "") ])

        assert_source_keys(row)
        assert_equal "V58.67", row[:source_icd_code]
        assert_equal ICD9, row[:source_icd_system]
        refute_equal ICD10, row[:source_icd_system]
        assert_nil row[:icd_code]
        assert_nil row[:icd_code_system]
      end

      test "an ICD-9 E code is ICD-9-CM" do
        row = first_row([ orqqpl_row(4, icd_code: "E849.0") ], [ irow(4, "") ])

        assert_source_keys(row)
        assert_equal "E849.0", row[:source_icd_code]
        assert_equal ICD9, row[:source_icd_system]
      end

      test "other ICD-9 shapes are ICD-9-CM" do
        [ "042", "V15.82", "250.00", "401.9" ].each do |code|
          row = first_row([ orqqpl_row(4, icd_code: code) ], [ irow(4, "") ])

          assert_source_keys(row)
          assert_equal code, row[:source_icd_code], code
          assert_equal ICD9, row[:source_icd_system], code
        end
      end

      test "an ICD-10 ORQQPL code is ICD-10-CM" do
        row = first_row([ orqqpl_row(4, icd_code: "E11.9", inactive_icd: false) ], [ irow(4, "E11.9") ])

        assert_source_keys(row)
        assert_equal "E11.9", row[:source_icd_code]
        assert_equal ICD10, row[:source_icd_system]
        assert_equal "E11.9", row[:icd_code]
        assert_equal ICD10, row[:icd_code_system]
      end

      test "an ICD-10 shaped ORQQPL code flagged inactive is still ICD-10-CM" do
        row = first_row([ orqqpl_row(4, icd_code: "I10", inactive_icd: true) ], [ irow(4, "") ])

        assert_source_keys(row)
        assert_equal "I10", row[:source_icd_code]
        assert_equal ICD10, row[:source_icd_system]
        assert_nil row[:icd_code]
        assert_nil row[:icd_code_system]
      end

      test "a nil ORQQPL code has no source code or system" do
        row = first_row([ orqqpl_row(4, icd_code: nil) ], [ irow(4, "I10") ])

        assert_source_keys(row)
        assert_nil row[:source_icd_code]
        assert_nil row[:source_icd_system]
        assert_equal "I10", row[:icd_code]
        assert_equal ICD10, row[:icd_code_system]
      end

      test "a blank ORQQPL code has no source code or system" do
        row = first_row([ orqqpl_row(4, icd_code: "   ") ], [ irow(4, "") ])

        assert_source_keys(row)
        assert_nil row[:source_icd_code]
        assert_nil row[:source_icd_system]
      end

      test "a padded ORQQPL code is stripped and otherwise unchanged" do
        row = first_row([ orqqpl_row(4, icd_code: " 250.00 ") ], [ irow(4, "E11.9") ])

        assert_source_keys(row)
        assert_equal "250.00", row[:source_icd_code]
        assert_equal ICD9, row[:source_icd_system]
      end

      test "an unshaped ORQQPL code is kept verbatim with no system" do
        [ "-1", "Invalid Code (not found in the ICD-9-CM system)" ].each do |raw|
          row = first_row([ orqqpl_row(4, icd_code: raw) ], [ irow(4, "") ])

          assert_source_keys(row)
          assert_equal raw, row[:source_icd_code], raw
          assert_nil row[:source_icd_system], raw
        end
      end

      test "the source code never comes from the integrated read" do
        row = first_row([ orqqpl_row(4, icd_code: nil) ], [ irow(4, "E11.9") ])

        assert_source_keys(row)
        assert_nil row[:source_icd_code]
      end

      test "the source keys are present when the integrated code is unusable" do
        row = first_row([ orqqpl_row(4, icd_code: "250.00") ], [ irow(4, "I10"), irow(4, "E11.9") ])

        assert_source_keys(row)
        assert_equal :unreadable, row[:icd_status]
        assert_equal "250.00", row[:source_icd_code]
        assert_equal ICD9, row[:source_icd_system]
        assert_nil row[:icd_code_system]
      end
    end
  end
end
