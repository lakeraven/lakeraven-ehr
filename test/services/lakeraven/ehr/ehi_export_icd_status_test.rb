# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class EhiExportIcdStatusTest < ActiveSupport::TestCase
      test "the internal icd_status key does not reach the Condition NDJSON" do
        original = Condition.method(:for_patient)
        original_patient = Patient.method(:find_by_dfn)
        Condition.define_singleton_method(:for_patient) do |_dfn|
          [ { ien: "4", icd_code: "I10", icd_status: :coded, description: "Synthetic", status: "A" } ]
        end
        Patient.define_singleton_method(:find_by_dfn) { |dfn| Patient.new(dfn: dfn.to_i, name: "Anderson,Alice", sex: "F", dob: 50.years.ago.to_date) }

        result = EhiExportService.new(patient_dfn: "12345").export
        file = result[:files].find { |f| f[:name] == "condition.ndjson" }

        assert file.present?
        refute_includes file[:content], "icd_status"
        assert_includes file[:content], "I10"
      ensure
        Condition.define_singleton_method(:for_patient, original)
        Patient.define_singleton_method(:find_by_dfn, original_patient)
      end
    end
  end
end
