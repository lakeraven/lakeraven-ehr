# frozen_string_literal: true

require "test_helper"

# A patient's RPMS health summary, by type (#1339). Read only, over
# RpmsRpc::HealthSummary (summary_types, for_patient). The broker client
# answers an error summary instead of raising for most failures; the gateway
# turns every one of them into Unreadable so a page never shows a partial or
# empty summary as complete.
#
# The summary is tested as a Hash: result[:type], result[:sections], and each
# section's [:name] and [:content].
module Lakeraven
  module EHR
    class HealthSummaryGatewayTest < ActiveSupport::TestCase
      include IhsFeatureAvailabilityTestHelper

      DFN = "3"
      TYPES = [ { ien: "7", name: "ADULT REGULAR" }, { ien: "9", name: "PEDIATRIC" } ].freeze

      class FakeHealthSummary
        attr_reader :type_calls, :calls

        def initialize(types: TYPES, summary: nil, raises: nil, types_raise: nil)
          @types = types
          @summary = summary
          @raises = raises
          @types_raise = types_raise
          @type_calls = 0
          @calls = []
        end

        def summary_types
          @type_calls += 1
          raise @types_raise if @types_raise

          @types.respond_to?(:map) ? @types.map { |t| t.is_a?(Hash) ? t.dup : t } : @types
        end

        def for_patient(dfn, summary_type: RpmsRpc::HealthSummary::DEFAULT_SUMMARY_TYPE)
          @calls << { dfn: dfn, summary_type: summary_type }
          raise @raises if @raises

          @summary.respond_to?(:call) ? @summary.call(dfn, summary_type) : @summary
        end
      end

      def summary(type = "ADULT REGULAR", sections: default_sections)
        { type: type, generated_at: Time.new(2026, 12, 1, 9, 0, 0), sections: sections, raw_content: "raw" }
      end

      def default_sections
        [
          { name: "DEMOGRAPHICS", content: "DEMO,ALICE  F  DOB 01/01/1980\n" },
          { name: "IMMUNIZATIONS", content: "TD  06/01/2020\n" }
        ]
      end

      def echoing_fake(**opts)
        FakeHealthSummary.new(summary: ->(_dfn, type) { summary(type) }, **opts)
      end

      # -- summary_types ---------------------------------------------------

      test "summary_types returns the site's type names in the client's order" do
        fake = FakeHealthSummary.new(types: [ { ien: "9", name: "PEDIATRIC" }, { ien: "7", name: "ADULT REGULAR" } ])

        assert_equal [ "PEDIATRIC", "ADULT REGULAR" ], HealthSummaryGateway.summary_types(via: fake)
      end

      test "summary_types: nil (the list could not be read whole) raises Unreadable" do
        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.summary_types(via: FakeHealthSummary.new(types: nil))
        end
      end

      [ { name: "ADULT REGULAR" }, "ADULT REGULAR", 7 ].each do |reply|
        test "summary_types: a non-Array reply (#{reply.class}) raises Unreadable" do
          assert_raises(HealthSummaryGateway::Unreadable) do
            HealthSummaryGateway.summary_types(via: FakeHealthSummary.new(types: reply))
          end
        end
      end

      [ { ien: "8", name: "" }, { ien: "8", name: "  " }, { ien: "8", name: nil }, { ien: "8" }, { ien: "8", name: 8 }, "PEDIATRIC" ].each do |row|
        test "summary_types: a row without a non-blank String name (#{row.inspect}) raises Unreadable" do
          assert_raises(HealthSummaryGateway::Unreadable) do
            HealthSummaryGateway.summary_types(via: FakeHealthSummary.new(types: [ TYPES.first, row ]))
          end
        end
      end

      test "summary_types lets an RpcError raise through" do
        fake = FakeHealthSummary.new(types_raise: RpmsRpc::Client::RpcError.new("types failed"))

        assert_raises(RpmsRpc::Client::RpcError) { HealthSummaryGateway.summary_types(via: fake) }
      end

      test "summary_types reads RpmsRpc::HealthSummary by default" do
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types, with: TYPES.map(&:dup))

        assert_equal [ "ADULT REGULAR", "PEDIATRIC" ], HealthSummaryGateway.summary_types
        assert_equal 1, RpmsStandIn.calls(RpmsRpc::HealthSummary, :summary_types).size
      end

      # -- for_patient -----------------------------------------------------

      test "for_patient returns the summary's type and its sections" do
        fake = echoing_fake

        result = HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)

        assert_equal "ADULT REGULAR", result[:type]
        assert_equal [ "DEMOGRAPHICS", "IMMUNIZATIONS" ], result[:sections].map { |s| s[:name] }
        assert_equal "TD  06/01/2020\n", result[:sections].last[:content]
        assert(result[:sections].all? { |s| s[:name].is_a?(String) && s[:content].is_a?(String) })
        assert_equal [ { dfn: DFN, summary_type: "ADULT REGULAR" } ], fake.calls.map { |c| c.merge(dfn: c[:dfn].to_s) }
      end

      test "for_patient asks for the type requested" do
        fake = echoing_fake

        result = HealthSummaryGateway.for_patient(DFN, summary_type: "PEDIATRIC", via: fake)

        assert_equal "PEDIATRIC", result[:type]
        assert_equal [ "PEDIATRIC" ], fake.calls.map { |c| c[:summary_type] }
      end

      test "for_patient matches the type name case-insensitively and sends the site's spelling" do
        fake = echoing_fake

        result = HealthSummaryGateway.for_patient(DFN, summary_type: "pediatric", via: fake)

        assert_equal [ "PEDIATRIC" ], fake.calls.map { |c| c[:summary_type] }
        assert_equal "PEDIATRIC", result[:type]
      end

      test "for_patient asks for the canonical dfn (03 reads 3)" do
        fake = echoing_fake

        HealthSummaryGateway.for_patient("03", summary_type: "ADULT REGULAR", via: fake)

        assert_equal [ "3" ], fake.calls.map { |c| c[:dfn].to_s }
      end

      [ nil, "0", "abc", "" ].each do |dfn|
        test "dfn #{dfn.inspect} names no patient: Unreadable, and the summary is never asked for" do
          fake = echoing_fake

          assert_raises(HealthSummaryGateway::Unreadable) do
            HealthSummaryGateway.for_patient(dfn, summary_type: "ADULT REGULAR", via: fake)
          end
          assert_empty fake.calls
        end
      end

      test "a type not on file raises UnknownSummaryType without asking for the summary" do
        fake = echoing_fake

        assert_raises(HealthSummaryGateway::UnknownSummaryType) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "NOT A TYPE", via: fake)
        end
        assert_operator fake.type_calls, :>=, 1, "the gateway reads the site's types itself"
        assert_empty fake.calls
      end

      test "unreadable types raise Unreadable without asking for the summary" do
        fake = echoing_fake(types: nil)

        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
        assert_empty fake.calls
      end

      test "an error summary (type ERROR with an error) raises Unreadable" do
        fake = FakeHealthSummary.new(summary: { type: "ERROR", generated_at: Time.now, sections: [], error: "No data for patient" })

        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
      end

      test "a summary carrying an :error key raises Unreadable even with sections" do
        fake = FakeHealthSummary.new(summary: summary.merge(error: "report fault"))

        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
      end

      test "a summary with zero sections raises Unreadable, never reads as an empty summary" do
        fake = FakeHealthSummary.new(summary: summary(sections: []))

        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
      end

      test "a summary with nil sections raises Unreadable" do
        fake = FakeHealthSummary.new(summary: summary(sections: nil))

        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
      end

      test "a reply of a type other than the one asked raises Unreadable" do
        fake = FakeHealthSummary.new(summary: summary("PEDIATRIC"))

        assert_raises(HealthSummaryGateway::Unreadable) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
      end

      [ nil, "ADULT REGULAR", [ { name: "DEMOGRAPHICS", content: "x" } ] ].each do |reply|
        test "a non-Hash reply (#{reply.class}) raises Unreadable" do
          assert_raises(HealthSummaryGateway::Unreadable) do
            HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: FakeHealthSummary.new(summary: reply))
          end
        end
      end

      [ { content: "x\n" }, { name: nil, content: "x\n" }, { name: 5, content: "x\n" } ].each do |section|
        test "a section without a String name (#{section.inspect}) raises Unreadable" do
          fake = FakeHealthSummary.new(summary: summary(sections: [ default_sections.first, section ]))

          assert_raises(HealthSummaryGateway::Unreadable) do
            HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
          end
        end
      end

      test "an RpcError from for_patient raises through unchanged" do
        error = RpmsRpc::Client::RpcError.new("broker fault")
        fake = FakeHealthSummary.new(raises: error)

        raised = assert_raises(RpmsRpc::Client::RpcError) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
        assert_same error, raised
      end

      test "a refusal (RpcRefusedError) raises through unchanged" do
        fake = FakeHealthSummary.new(raises: RpmsRpc::Client::RpcRefusedError.new("not permitted"))

        assert_raises(RpmsRpc::Client::RpcRefusedError) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
      end

      test "an RpcError reading the types raises through without asking for the summary" do
        fake = echoing_fake(types_raise: RpmsRpc::Client::RpcError.new("types failed"))

        assert_raises(RpmsRpc::Client::RpcError) do
          HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
        end
        assert_empty fake.calls
      end

      test "for_patient reads RpmsRpc::HealthSummary by default" do
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types, with: TYPES.map(&:dup))
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :for_patient, DFN, with: summary)

        result = HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR")

        assert_equal "ADULT REGULAR", result[:type]
        calls = RpmsStandIn.calls(RpmsRpc::HealthSummary, :for_patient)
        assert_equal 1, calls.size
        assert_equal "ADULT REGULAR", calls.first[:kwargs][:summary_type]
      end

      # -- capability ------------------------------------------------------

      test "summary_types on a backend without pcc_screens raises FeatureUnavailable without calling RPMS" do
        fake = echoing_fake

        with_restricted_backend do
          assert_feature_unavailable(:pcc_screens) { HealthSummaryGateway.summary_types(via: fake) }
        end
        assert_equal 0, fake.type_calls
      end

      test "for_patient on a backend without pcc_screens raises FeatureUnavailable without calling RPMS" do
        fake = echoing_fake

        with_restricted_backend do
          assert_feature_unavailable(:pcc_screens) do
            HealthSummaryGateway.for_patient(DFN, summary_type: "ADULT REGULAR", via: fake)
          end
        end
        assert_equal 0, fake.type_calls
        assert_empty fake.calls
      end
    end
  end
end
