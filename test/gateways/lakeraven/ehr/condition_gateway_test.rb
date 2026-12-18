# frozen_string_literal: true

require "test_helper"
# capture_problem_calls touches RpmsRpc::Problem before ConditionGateway (which requires it)
# is first referenced; without this the file fails on any order that runs a capture test first.
require "rpms_rpc/api/problem"

# Tests for ConditionGateway — engine wrapper around RpmsRpc::Problem.
# Engine vocabulary is "Condition" (matches app/models/lakeraven/ehr/condition.rb);
# rpms-rpc vocabulary is "Problem".
module Lakeraven
  module EHR
    class ConditionGatewayTest < ActiveSupport::TestCase
      # --- read: for_patient ---

      test "for_patient returns the seeded problem list" do
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [
          { ien: "1", icd_code: "E11.9", description: "Type 2 diabetes", status: "A", inactive_icd: false }
        ])

        result = ConditionGateway.for_patient(1)

        assert_kind_of Array, result
        assert_equal "E11.9", result.first[:icd_code]
      end

      # --- read: ICD-10 code from the IHS integrated read (#1305) ---
      #
      # On RPMS, ORQQPL LIST (Problem.for_patient) answers piece 4 as
      # "Invalid Code (not found in the ICD-9-CM system)", so the gem returns
      # icd_code: nil on every row. BGOPROB GET (Problem.integrated) answers the
      # same problems, keyed by the same IEN (an Integer there, a String in
      # ORQQPL), with the ICD-10 code. The gateway lists ORQQPL's rows and takes
      # each row's code from the integrated read.

      ORQQPL_UNCODED = [
        { ien: "4", icd_code: nil, description: "Type 2 diabetes mellitus", status: "A", inactive_icd: true },
        { ien: "5", icd_code: nil, description: "Essential hypertension", status: "A", inactive_icd: true },
        { ien: "6", icd_code: nil, description: "Chest wall pain", status: "I", inactive_icd: true }
      ].freeze

      def answer_orqqpl(rows = ORQQPL_UNCODED)
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 4, with: rows.map(&:dup))
      end

      def answer_integrated(rows = nil, &block)
        block ||= ->(*, **) { rows.map(&:dup) }
        RpmsStandIn.answer(RpmsRpc::Problem, :integrated, &block)
      end

      def integrated_row(ien, code, narrative)
        { ien: ien, narrative: "#{narrative} | ", icd_code: code, status: "CHRONIC" }
      end

      def by_ien(result)
        result.to_h { |row| [ row[:ien].to_s, row ] }
      end

      test "for_patient fills an uncoded ORQQPL row with the integrated read's ICD-10 code" do
        answer_orqqpl
        answer_integrated([ integrated_row(4, "E11.9", "Type 2 diabetes mellitus"),
                            integrated_row(5, "I10", "Essential hypertension"),
                            integrated_row(6, "R07.89", "Chest wall pain") ])

        rows = by_ien(ConditionGateway.for_patient(4))

        assert_equal "E11.9", rows["4"][:icd_code]
        assert_equal :coded, rows["4"][:icd_status]
        assert_equal "R07.89", rows["6"][:icd_code], "an inactive problem is matched too"
      end

      test "for_patient drops the trailing dot RPMS stores on an ICD-10 category" do
        answer_orqqpl
        answer_integrated([ integrated_row(5, "I10.", "Essential hypertension") ])

        rows = by_ien(ConditionGateway.for_patient(4))

        assert_equal "I10", rows["5"][:icd_code]
        assert_equal :coded, rows["5"][:icd_status]
      end

      test "for_patient keeps ORQQPL's list, order and status" do
        answer_orqqpl
        answer_integrated([ integrated_row(6, "R07.89", "Chest wall pain"),
                            integrated_row(4, "E11.9", "Type 2 diabetes mellitus"),
                            integrated_row(5, "I10", "Essential hypertension") ])

        result = ConditionGateway.for_patient(4)

        assert_equal %w[4 5 6], result.map { |row| row[:ien].to_s }
        assert_equal %w[A A I], result.map { |row| row[:status] }
        assert_equal [ "Type 2 diabetes mellitus", "Essential hypertension", "Chest wall pain" ],
                     result.map { |row| row[:description] }
      end

      test "for_patient asks the integrated read for every status" do
        answer_orqqpl
        answer_integrated([])

        ConditionGateway.for_patient(4)

        calls = RpmsStandIn.calls(RpmsRpc::Problem, :integrated)
        assert_equal 1, calls.length, "the integrated read is asked once per problem list"
        assert_equal "4", calls.first[:args].first.to_s
        assert_equal({ statuses: "ASEORIP" }, calls.first[:kwargs])
      end

      test "for_patient marks a problem not coded when the integrated row has no code" do
        answer_orqqpl
        answer_integrated([ integrated_row(4, "", "Type 2 diabetes mellitus"),
                            integrated_row(5, nil, "Essential hypertension") ])

        rows = by_ien(ConditionGateway.for_patient(4))

        [ "4", "5" ].each do |ien|
          assert rows[ien][:icd_code].blank?, "problem #{ien} has no code"
          assert_equal :not_coded, rows[ien][:icd_status], "problem #{ien}"
        end
      end

      test "for_patient keeps ORQQPL's own code when the integrated row has none" do
        answer_orqqpl([ { ien: "4", icd_code: "E11.9", description: "Type 2 diabetes mellitus", status: "A", inactive_icd: false } ])
        answer_integrated([ integrated_row(4, "", "Type 2 diabetes mellitus") ])

        row = ConditionGateway.for_patient(4).first

        assert_equal "E11.9", row[:icd_code]
        assert_equal :coded, row[:icd_status]
      end

      test "for_patient still lists the problems when the integrated read fails, and says the code could not be read" do
        answer_orqqpl
        answer_integrated { |*, **| raise RpmsRpc::Client::RpcError, "BGOPROB GET failed" }

        result = ConditionGateway.for_patient(4)

        assert_equal %w[4 5 6], result.map { |row| row[:ien].to_s }
        result.each do |row|
          assert_nil row[:icd_code]
          assert_equal :unreadable, row[:icd_status], "a failed code read is not 'not coded'"
        end
      end

      test "for_patient treats an integrated answer that is not a list as unreadable" do
        answer_orqqpl
        answer_integrated { |*, **| "-1^error" }

        result = ConditionGateway.for_patient(4)

        assert_equal 3, result.length
        assert_equal [ :unreadable ], result.map { |row| row[:icd_status] }.uniq
      end

      test "for_patient keeps ORQQPL's own code when the integrated read fails" do
        answer_orqqpl([ { ien: "4", icd_code: "E11.9", description: "Type 2 diabetes mellitus", status: "A", inactive_icd: false } ])
        answer_integrated { |*, **| raise RpmsRpc::Client::RpcError, "BGOPROB GET failed" }

        row = ConditionGateway.for_patient(4).first

        assert_equal "E11.9", row[:icd_code]
        assert_equal :coded, row[:icd_status]
      end

      test "for_patient says the code could not be read for a problem the integrated read does not list" do
        answer_orqqpl
        answer_integrated([ integrated_row(4, "E11.9", "Type 2 diabetes mellitus") ])

        rows = by_ien(ConditionGateway.for_patient(4))

        assert_equal :coded, rows["4"][:icd_status]
        [ "5", "6" ].each do |ien|
          assert_nil rows[ien][:icd_code]
          assert_equal :unreadable, rows[ien][:icd_status], "problem #{ien} is missing from the integrated read"
        end
      end

      test "for_patient never takes a code from the problem's text" do
        answer_orqqpl([ { ien: "4", icd_code: nil, description: "Type 2 diabetes mellitus (E11.9)", status: "A", inactive_icd: true } ])
        answer_integrated([ { ien: 4, narrative: "Type 2 diabetes mellitus (E11.9) | ", icd_code: "", status: "CHRONIC" } ])

        row = ConditionGateway.for_patient(4).first

        assert row[:icd_code].blank?
        assert_equal :not_coded, row[:icd_status]
      end

      # --- write: add / update / delete ---

      # rpms-rpc#693: Problem.add, update and delete file through BGOPROB SET / DEL
      # and read the PROBLEM entry back with DDR; the gem's live spec proves the
      # filing. Here: that the gateway hands a coded problem to the gem and
      # returns its answer.
      test "add hands a coded problem to RpmsRpc::Problem.add and returns its answer" do
        problem = { icd_code: "E11.9", description: "Type 2 diabetes" }
        with_recording_stub(RpmsRpc::Problem, :add, { success: true, ien: 55 }) do |calls|
          assert_equal({ success: true, ien: 55 }, ConditionGateway.add(1, problem))
          assert_equal [ { args: [ "1", problem ], kwargs: {} } ], calls
        end
      end

      test "update hands the change to RpmsRpc::Problem.update and returns its answer" do
        with_recording_stub(RpmsRpc::Problem, :update, { success: true, ien: 55 }) do |calls|
          assert_equal({ success: true, ien: 55 }, ConditionGateway.update(1, 55, { status: "I" }))
          assert_equal [ { args: [ "1", "55", { status: "I" } ], kwargs: {} } ], calls
        end
      end

      test "delete hands the reason to RpmsRpc::Problem.delete and returns its answer" do
        with_recording_stub(RpmsRpc::Problem, :delete, { success: true, ien: 55 }) do |calls|
          assert_equal({ success: true, ien: 55 }, ConditionGateway.delete(1, 55, reason: "Entered in error"))
          assert_equal [ { args: [ "1", "55" ], kwargs: { reason: "Entered in error" } } ], calls
        end
      end

      test "delete surfaces a server error reply as failure" do
        # What RpmsRpc::Problem.delete returns when RPMS refuses the delete
        # with "-1^text": a failure carrying the reply, and no IEN.
        RpmsStandIn.answer(RpmsRpc::Problem, :delete, 1, 66,
                           with: { success: false, ien: nil, raw: "-1^Cannot delete" })

        result = ConditionGateway.delete(1, 66, reason: "Wrong patient")

        refute result[:success]
        assert_nil result[:ien]
      end

      test "add returns failure for invalid dfn" do
        result = ConditionGateway.add(nil, { icd_code: "E11.9" })

        refute result[:success]
      end

      test "add does not write an F10-F19 code to the shared problem list" do
        before = RpmsRpc.client.received_calls.length

        result = ConditionGateway.add("123", {
          code: "F11.20",
          display: "Opioid dependence",
          code_system: "http://hl7.org/fhir/sid/icd-10-cm"
        })

        refute result[:success]
        assert_nil result[:ien]
        assert_match(/F10-F19/, result[:error])
        assert_match(/no per-record sensitivity flag/, result[:error])
        assert_match(/no Part 2 store/, result[:error])
        assert_equal before, RpmsRpc.client.received_calls.length
      end

      test "add refuses a problem it cannot classify" do
        before = RpmsRpc.client.received_calls.length

        result = ConditionGateway.add(1, { description: "Opioid dependence" })

        refute result[:success]
        assert_match(/could not be classified/, result[:error])
        assert_equal before, RpmsRpc.client.received_calls.length
      end

      test "add still writes an ICD-10-CM code outside F10-F19" do
        result = with_stub(RpmsRpc::Problem, :add, { success: true, ien: 56 }) do
          ConditionGateway.add(8, { icd_code: "F32.1", description: "Major depressive disorder" })
        end

        assert result[:success]
        assert_equal 56, result[:ien]
      end

      test "update does not write an F10-F19 code onto the shared problem list" do
        before = RpmsRpc.client.received_calls.length

        result = ConditionGateway.update(1, 55, { icd_code: "F11.20" })

        refute result[:success]
        assert_match(/F10-F19/, result[:error])
        assert_equal before, RpmsRpc.client.received_calls.length
      end

      # --- Gate findings on #568 (OpenAI/Sol), each reproduced then closed ---
      #
      # These are regression tests for three ways a substance-use diagnosis
      # reached the shared RPMS problem list despite the #560 write block.
      # That file has no per-record sensitivity flag (ADR 0006), so each of
      # these was an irreversible write.

      # Z71.41 is a VALID ICD-10-CM code outside F10-F19, so the range check
      # called it :not_sud and wrote it. Codes verified against the ICD-10-CM
      # FY2026 set, not guessed.
      test "a substance-use counseling code outside F10-F19 is refused" do
        [ "Z71.4", "Z71.41", "Z71.42", "Z71.5", "Z71.51", "Z71.52" ].each do |code|
          calls = capture_problem_calls(:add) do
            ConditionGateway.add("1", { code: code, display: "counseling" })
          end
          assert_empty calls, "#{code} reached the shared RPMS problem list"
        end
      end

      # F55 is abuse of NON-psychoactive substances (antacids, laxatives,
      # vitamins). Not alcohol or drug abuse, so not a Part 2 record, so it
      # must still be writable -- the block has to be narrow as well as closed.
      test "abuse of non-psychoactive substances is still written" do
        calls = capture_problem_calls(:add) do
          ConditionGateway.add("1", { code: "F55.2", display: "Abuse of laxatives" })
        end
        refute_empty calls, "F55.2 is not a Part 2 record and must not be refused"
      end

      # The classifier stopped at the first code-bearing key it found, so a
      # safe-looking :code shadowed an F10-F19 :icd_code. Precedence between
      # fields is not a safety property.
      test "an F10-F19 code in icd_code is refused even when code looks safe" do
        calls = capture_problem_calls(:add) do
          ConditionGateway.add("1", { code: "E11.9", icd_code: "F11.20", display: "diabetes" })
        end
        assert_empty calls, "a shadowed F11.20 reached the shared RPMS problem list"
      end

      # An update with no code was waved through unclassified. This gateway
      # cannot re-read the stored row, so it cannot know what is being
      # amended -- and absence of a code is not evidence the change is safe.
      test "an update rewriting clinical text with no code is refused" do
        calls = capture_problem_calls(:update) do
          ConditionGateway.update("1", 55, { display: "Opioid use disorder" })
        end
        assert_empty calls, "an uncoded narrative update reached the shared RPMS problem list"
      end

      # The block must stay NARROW. Refusing every uncoded update broke
      # marking a problem inactive, which carries no diagnosis at all.
      # Over-blocking a legitimate administrative write is its own defect.
      test "an administrative-only update is still written" do
        calls = capture_problem_calls(:update) do
          ConditionGateway.update("1", 55, { status: "I" })
        end
        refute_empty calls, "a status-only update must not be refused"
      end

      private

      def capture_problem_calls(method_name)
        calls = []
        original = RpmsRpc::Problem.method(method_name)
        RpmsRpc::Problem.define_singleton_method(method_name) do |*args, **kwargs|
          calls << { args: args, kwargs: kwargs }
          "1^^1"
        end
        yield
        calls
      ensure
        RpmsRpc::Problem.define_singleton_method(method_name, original)
      end
    end
  end
end
