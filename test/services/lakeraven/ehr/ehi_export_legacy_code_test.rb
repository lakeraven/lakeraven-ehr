# frozen_string_literal: true

require "test_helper"
require "rpms_rpc/api/problem"

module Lakeraven
  module EHR
    # #1305 amendment: condition.ndjson, read through the real
    # ConditionGateway, keeps RPMS's legacy ICD-9 code under its own system.
    class EhiExportLegacyCodeTest < ActiveSupport::TestCase
      ICD9 = "http://hl7.org/fhir/sid/icd-9-cm"
      ICD10 = "http://hl7.org/fhir/sid/icd-10-cm"
      ICD9_SHAPE = /\A(?:\d{3}(?:\.\d{1,2})?|V\d{2}(?:\.\d{1,2})?|E\d{3}(?:\.\d)?)\z/

      ORQQPL = [
        { ien: "4", icd_code: "250.00", description: "Synthetic problem 4", status: "A", inactive_icd: true },
        { ien: "5", icd_code: "401.9", description: "Synthetic problem 5", status: "A", inactive_icd: true }
      ].freeze

      INTEGRATED = [
        { ien: "4", narrative: "x | ", icd_code: "E11.9", status: "CHRONIC" },
        { ien: "5", narrative: "x | ", icd_code: "", status: "CHRONIC" }
      ].freeze

      def condition_lines
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 4, with: ORQQPL.map(&:dup))
        RpmsStandIn.answer(RpmsRpc::Problem, :integrated) { |*, **| INTEGRATED.map(&:dup) }
        original_patient = Patient.method(:find_by_dfn)
        Patient.define_singleton_method(:find_by_dfn) { |dfn| Patient.new(dfn: dfn.to_i, name: "Anderson,Alice", sex: "F", dob: 50.years.ago.to_date) }

        result = EhiExportService.new(patient_dfn: "4").export
        assert result[:success], "export failed: #{result[:errors].inspect}"
        file = result[:files].find { |f| f[:name] == "condition.ndjson" }
        file[:content].lines.map { |line| JSON.parse(line) }
      ensure
        Patient.define_singleton_method(:find_by_dfn, original_patient)
      end

      def line_for(lines, ien) = lines.find { |line| line["ien"].to_s == ien }

      test "the export reads conditions through the gateway" do
        lines = condition_lines

        assert_equal %w[4 5], lines.map { |line| line["ien"].to_s }
      end

      test "an ICD-9 row coded by the integrated read exports both codes under their own systems" do
        line = line_for(condition_lines, "4")

        assert_equal "E11.9", line["icd_code"]
        assert_equal ICD10, line["icd_code_system"]
        assert_equal "250.00", line["source_icd_code"]
        assert_equal ICD9, line["source_icd_system"]
        assert_equal "coded", line["icd_status"]
      end

      test "an ICD-9 row with a blank integrated code keeps its legacy code and a null ICD-10 code" do
        line = line_for(condition_lines, "5")

        assert line.key?("icd_code"), "line is missing icd_code"
        assert_nil line["icd_code"]
        assert line.key?("icd_code_system"), "line is missing icd_code_system"
        assert_nil line["icd_code_system"]
        assert_equal "401.9", line["source_icd_code"]
        assert_equal ICD9, line["source_icd_system"]
        assert_equal "unreadable", line["icd_status"]
      end

      test "no line puts an ICD-9 code under icd_code or the ICD-10-CM system" do
        lines = condition_lines

        lines.each do |line|
          refute_match ICD9_SHAPE, line["icd_code"].to_s, line.inspect
          assert line.key?("source_icd_system"), "line is missing source_icd_system: #{line.inspect}"
          if line["source_icd_code"].to_s.match?(ICD9_SHAPE)
            assert_equal ICD9, line["source_icd_system"], line.inspect
          end
          if line["icd_code_system"] == ICD10
            refute_match ICD9_SHAPE, line["icd_code"].to_s, line.inspect
          end
          if line["source_icd_system"] == ICD10
            refute_match ICD9_SHAPE, line["source_icd_code"].to_s, line.inspect
          end
        end
        assert(lines.any? { |line| line["source_icd_code"] == "250.00" }, "the ICD-9 code was dropped")
        assert(lines.any? { |line| line["source_icd_code"] == "401.9" }, "the ICD-9 code was dropped")
      end
    end
  end
end
