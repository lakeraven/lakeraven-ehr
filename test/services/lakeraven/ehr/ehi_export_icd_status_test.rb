# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class EhiExportIcdStatusTest < ActiveSupport::TestCase
      def condition_rows(rows)
        original = Condition.method(:for_patient)
        original_patient = Patient.method(:find_by_dfn)
        Condition.define_singleton_method(:for_patient) { |_dfn| rows }
        Patient.define_singleton_method(:find_by_dfn) { |dfn| Patient.new(dfn: dfn.to_i, name: "Anderson,Alice", sex: "F", dob: 50.years.ago.to_date) }

        result = EhiExportService.new(patient_dfn: "12345").export
        file = result[:files].find { |f| f[:name] == "condition.ndjson" }
        file[:content].lines.map { |line| JSON.parse(line) }
      ensure
        Condition.define_singleton_method(:for_patient, original)
        Patient.define_singleton_method(:find_by_dfn, original_patient)
      end

      test "a coded row keeps its code, status and other raw fields" do
        row = condition_rows([ { ien: "4", icd_code: "I10", icd_status: :coded, description: "Synthetic",
                                 status: "A", onset_date: "2020-01-02", service_connected: true, priority: "P" } ]).first

        assert_equal "I10", row["icd_code"]
        assert_equal "coded", row["icd_status"]
        assert_equal "2020-01-02", row["onset_date"]
        assert_equal true, row["service_connected"]
        assert_equal "P", row["priority"]
      end

      test "an unreadable row exports a null code and unreadable status" do
        row = condition_rows([ { ien: "4", icd_code: nil, icd_status: :unreadable, description: "Synthetic", status: "A" } ]).first

        assert_nil row["icd_code"]
        assert_equal "unreadable", row["icd_status"]
      end

      test "a not-coded row exports not_coded status" do
        row = condition_rows([ { ien: "4", icd_code: nil, icd_status: :not_coded, description: "Synthetic", status: "A" } ]).first

        assert_equal "not_coded", row["icd_status"]
      end
    end
  end
end
