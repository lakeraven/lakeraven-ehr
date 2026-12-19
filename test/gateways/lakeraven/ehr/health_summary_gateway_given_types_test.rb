# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/health_summary_report_text"

# HealthSummaryGateway.for_patient with the site's type names already read
# (the controller reads summary_types once and passes them, #1339).
module Lakeraven
  module EHR
    class HealthSummaryGatewayGivenTypesTest < ActiveSupport::TestCase
      class Fake
        attr_reader :type_calls, :calls

        def initialize
          @type_calls = 0
          @calls = []
        end

        def summary_types
          @type_calls += 1
          [ { ien: "7", name: "ADULT REGULAR" } ]
        end

        def for_patient(dfn, summary_type:)
          @calls << [ dfn, summary_type ]
          sections = [ { name: "DEMOGRAPHICS", content: "DEMO,ALICE\n" } ]
          { type: summary_type, sections: sections, raw_content: HealthSummaryReportText.report(summary_type, sections) }
        end
      end

      test "given types are used instead of reading them again, matched case-insensitively" do
        fake = Fake.new

        result = HealthSummaryGateway.for_patient("3", summary_type: "pediatric", via: fake, types: [ "PEDIATRIC" ])

        assert_equal "PEDIATRIC", result[:type]
        assert_equal 0, fake.type_calls
        assert_equal [ [ "3", "PEDIATRIC" ] ], fake.calls.map { |dfn, type| [ dfn.to_s, type ] }
      end

      test "a type not among the given types raises UnknownSummaryType without asking for the summary" do
        fake = Fake.new

        assert_raises(HealthSummaryGateway::UnknownSummaryType) do
          HealthSummaryGateway.for_patient("3", summary_type: "ADULT REGULAR", via: fake, types: [ "PEDIATRIC" ])
        end
        assert_empty fake.calls
      end

      [ "PEDIATRIC", [ "" ], [ nil ], [ 7 ] ].each do |types|
        test "given types that are not a list of names (#{types.inspect}) raise Unreadable" do
          fake = Fake.new

          assert_raises(HealthSummaryGateway::Unreadable) do
            HealthSummaryGateway.for_patient("3", summary_type: "PEDIATRIC", via: fake, types: types)
          end
          assert_empty fake.calls
        end
      end
    end
  end
end
