# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ConditionUnreadableCodeTest < ActiveSupport::TestCase
      test "to_fhir still emits code with a data-absent-reason when nothing else is known" do
        condition = Condition.new(ien: "1", patient_dfn: "1", code_unreadable: true)

        assert_equal({ extension: [ { url: Condition::DATA_ABSENT_REASON, valueCode: "unknown" } ] },
                     condition.to_fhir[:code])
      end
    end
  end
end
