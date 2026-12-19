# frozen_string_literal: true

require "test_helper"
require "rpms_rpc/api/problem"

module Lakeraven
  module EHR
    # Follow-up cases for #1305: pass-through errors, code shape, ORQQPL
    # fallback precedence, duplicate IENs.
    class ConditionGatewayIcdHardeningTest < ActiveSupport::TestCase
      MARKER = "synthetic-marker-detail"

      def orqqpl_row(ien, icd_code: nil, inactive_icd: true)
        { ien: ien.to_s, icd_code: icd_code, description: "Synthetic problem #{ien}", status: "A", inactive_icd: inactive_icd }
      end

      def answer(orqqpl, integrated = nil, &block)
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 4, with: orqqpl.map(&:dup))
        block ||= ->(*, **) { integrated.map(&:dup) }
        RpmsStandIn.answer(RpmsRpc::Problem, :integrated, &block)
      end

      def irow(ien, code) = { ien: ien, narrative: "x | ", icd_code: code, status: "CHRONIC" }

      def first_row(orqqpl, integrated = nil, &block)
        answer(orqqpl, integrated, &block)
        ConditionGateway.for_patient(4).first
      end

      test "pass-through errors from the integrated read propagate" do
        [ RpmsSessions::SignInAgain, AuditedBroker::UnrecordedAccessError ].each do |klass|
          answer([ orqqpl_row(4) ]) { |*, **| raise klass, MARKER }
          assert_raises(klass) { ConditionGateway.for_patient(4) }
        end
      end

      test "an RpcError from the integrated read is logged without its message and rows are unreadable" do
        log = StringIO.new
        original = Rails.logger
        Rails.logger = ActiveSupport::Logger.new(log)
        begin
          row = first_row([ orqqpl_row(4) ]) { |*, **| raise RpmsRpc::Client::RpcError, MARKER }
        ensure
          Rails.logger = original
        end

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
        assert_includes log.string, "RpcError"
        refute_includes log.string, MARKER
      end

      test "a non-list integrated answer is logged by class without its content and rows are unreadable" do
        {
          "String" => "-1^#{MARKER}",
          "NilClass" => nil,
          "Hash" => { ien: "4", icd_code: "I10", error: MARKER }
        }.each do |class_name, returned|
          log = StringIO.new
          original = Rails.logger
          Rails.logger = ActiveSupport::Logger.new(log)
          begin
            row = first_row([ orqqpl_row(4) ]) { |*, **| returned }
          ensure
            Rails.logger = original
          end

          assert_equal :unreadable, row[:icd_status], class_name
          assert_nil row[:icd_code], class_name
          assert_includes log.string, "[conditions] integrated code read", class_name
          assert_includes log.string, class_name
          refute_includes log.string, MARKER, class_name
        end
      end

      test "a nonblank malformed integrated value with a blank own code is unreadable, not not coded" do
        [ ".", " . ", "..", "I10.." ].each do |bad|
          row = first_row([ orqqpl_row(4) ], [ irow(4, bad) ])

          assert_equal :unreadable, row[:icd_status], bad.inspect
          assert_nil row[:icd_code], bad.inspect
        end
      end

      test "an integrated value that is not ICD-10-CM shaped is unreadable and never shown" do
        [ "-1", "Invalid Code (not found in the ICD-9-CM system)", "ZZZ.999", "203.1", "i10" ].each do |bad|
          row = first_row([ orqqpl_row(4, icd_code: "E11.9", inactive_icd: false) ], [ irow(4, bad) ])

          assert_equal :unreadable, row[:icd_status], bad
          assert_nil row[:icd_code], bad
        end
      end

      test "a shaped integrated code with one trailing dot is accepted" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, " I10. ") ])

        assert_equal "I10", row[:icd_code]
        assert_equal :coded, row[:icd_status]
      end

      test "a shaped integrated code wins over ORQQPL's own" do
        row = first_row([ orqqpl_row(4, icd_code: "E11.9", inactive_icd: false) ], [ irow(4, "I10") ])

        assert_equal "I10", row[:icd_code]
      end

      test "a blank integrated code with an inactive ORQQPL own code is unreadable" do
        row = first_row([ orqqpl_row(4, icd_code: "203.1", inactive_icd: true) ], [ irow(4, "") ])

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "an ORQQPL own code that is not shaped is not used and the row is unreadable" do
        row = first_row([ orqqpl_row(4, icd_code: "203.1", inactive_icd: false) ], [ irow(4, "") ])

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "an inactive ORQQPL own code is not used even when shaped" do
        row = first_row([ orqqpl_row(4, icd_code: "E11.9", inactive_icd: true) ], [ irow(4, "") ])

        assert_equal :unreadable, row[:icd_status]
      end

      test "an own V code with a blank integrated code is unreadable" do
        row = first_row([ orqqpl_row(4, icd_code: "V15.82", inactive_icd: false) ], [ irow(4, "") ])

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "a blank own code and a blank integrated code is not coded" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, "") ])

        assert_equal :not_coded, row[:icd_status]
      end

      test "a failed integrated read with an unshaped own code is unreadable" do
        row = first_row([ orqqpl_row(4, icd_code: "203.1", inactive_icd: false) ]) { |*, **| raise RpmsRpc::Client::RpcError, "x" }

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "duplicate IENs with different usable codes are unreadable" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, "I10"), irow(4, "E11.9") ])

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "duplicate IENs, one blank and one coded, are unreadable" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, ""), irow(4, "I10") ])

        assert_equal :unreadable, row[:icd_status]
      end

      test "duplicate IENs with the same code are fine" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, "I10"), irow(4, "I10.") ])

        assert_equal "I10", row[:icd_code]
        assert_equal :coded, row[:icd_status]
      end

      test "an ICD-9-CM V code from the integrated read is unreadable" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, "V15.82") ])

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "an ICD-9-CM V code as ORQQPL's own code is not usable" do
        row = first_row([ orqqpl_row(4, icd_code: "V58.67", inactive_icd: false) ]) { |*, **| raise RpmsRpc::Client::RpcError, MARKER }

        assert_equal :unreadable, row[:icd_status]
        assert_nil row[:icd_code]
      end

      test "an ICD-10-CM V code from the integrated read is coded" do
        row = first_row([ orqqpl_row(4) ], [ irow(4, "V95.40XA") ])

        assert_equal :coded, row[:icd_status]
        assert_equal "V95.40XA", row[:icd_code]
      end
    end
  end
end
