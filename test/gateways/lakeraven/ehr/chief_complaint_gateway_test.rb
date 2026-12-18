# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # The read side of the chief complaint (#1301): what RPMS files in V
    # NARRATIVE TEXT on a visit, read back through rpms-rpc's
    # ChiefComplaint.for_visit. Synthetic values only.
    class ChiefComplaintGatewayTest < ActiveSupport::TestCase
      include IhsFeatureAvailabilityTestHelper

      ENTRIES = [ { ien: 41, author_duz: 301, author_name: "PROVIDER,TEST", text: "Cough for three days" } ].freeze

      teardown { teardown_restricted_backend }

      test "for_visit returns what RpmsRpc::ChiefComplaint.for_visit returns, unchanged" do
        RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 4, with: ENTRIES)

        assert_equal ENTRIES, ChiefComplaintGateway.for_visit(4)
        assert_equal [ [ 4 ] ], RpmsStandIn.calls(RpmsRpc::ChiefComplaint, :for_visit).map { |c| c[:args] }
      end

      test "for_visit returns an empty list when none is recorded" do
        RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 4, with: [])

        assert_equal [], ChiefComplaintGateway.for_visit(4)
      end

      test "for_visit lets a broker error propagate" do
        RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 4) { |*| raise RpmsRpc::Client::RpcError, "SECRET-BROKER-DETAIL" }

        assert_raises(RpmsRpc::Client::RpcError) { ChiefComplaintGateway.for_visit(4) }
      end

      test "pcc_screens: for_visit raises FeatureUnavailable without calling rpms-rpc" do
        RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, with: ENTRIES)
        before = RpmsRpc.client.received_calls.length

        with_restricted_backend do
          assert_feature_unavailable(:pcc_screens) { ChiefComplaintGateway.for_visit(4) }
        end
        assert_empty RpmsStandIn.calls(RpmsRpc::ChiefComplaint, :for_visit)
        assert_no_rpc_calls_since(before)
      end
    end
  end
end
