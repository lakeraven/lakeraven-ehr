# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class EhiExportIcdStatusTest < ActiveSupport::TestCase
      def condition_ndjson(rows)
        original = Condition.method(:for_patient)
        original_patient = Patient.method(:find_by_dfn)
        Condition.define_singleton_method(:for_patient) { |_dfn| rows }
        Patient.define_singleton_method(:find_by_dfn) { |dfn| Patient.new(dfn: dfn.to_i, name: "Anderson,Alice", sex: "F", dob: 50.years.ago.to_date) }

        result = EhiExportService.new(patient_dfn: "12345").export
        result[:files].find { |f| f[:name] == "condition.ndjson" }
      ensure
        Condition.define_singleton_method(:for_patient, original)
        Patient.define_singleton_method(:find_by_dfn, original_patient)
      end

      test "a coded row exports an icd-10-cm coding and no icd_status" do
        file = condition_ndjson([ { ien: "4", icd_code: "I10", icd_status: :coded, description: "Synthetic", status: "A" } ])

        assert file.present?
        refute_includes file[:content], "icd_status"
        assert_includes file[:content], "I10"
        assert_includes file[:content], "icd-10-cm"
      end

      test "an unreadable row exports the data-absent-reason on code" do
        file = condition_ndjson([ { ien: "4", icd_code: nil, icd_status: :unreadable, description: "Synthetic", status: "A" } ])

        assert file.present?
        refute_includes file[:content], "icd_status"
        assert_includes file[:content], "data-absent-reason"
      end
    end
  end
end
