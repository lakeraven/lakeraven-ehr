# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ContextBrokerTest < ActiveSupport::TestCase
      SESSION_A = "sess-synthetic-a"
      SESSION_B = "sess-synthetic-b"
      STORAGE_PROBE_SESSION = "sess-synthetic-storage-probe"

      setup do
        @test_subscriptions = []
        AuditEvent.delete_all
        SessionContext.delete_all
        ContextBroker.clear(session_id: SESSION_A)
        ContextBroker.clear(session_id: SESSION_B)
        ContextBroker.clear(session_id: STORAGE_PROBE_SESSION)
      end

      teardown do
        @test_subscriptions&.each(&:unsubscribe)
        @test_subscriptions&.clear
      end

      # =====================================================================
      # set_patient — validation
      # =====================================================================

      test "set_patient rejects non-digit dfn with ArgumentError and leaves context unchanged" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        [ nil, "", "abc", "12/3", "Patient/12" ].each do |bad|
          events.clear
          assert_raises(ArgumentError) { ContextBroker.set_patient(bad, session_id: SESSION_A) }
          assert_equal({ patient_dfn: "100001", visit_ien: "5001" }, ContextBroker.current(session_id: SESSION_A))
          assert_empty events
        end
      end

      test "set_patient rejects blank session_id" do
        assert_raises(ArgumentError) { ContextBroker.set_patient("100001", session_id: nil) }
        assert_raises(ArgumentError) { ContextBroker.set_patient("100001", session_id: "") }
      end

      test "set_patient accepts integer dfn and stores it as a string" do
        current = ContextBroker.set_patient(100_002, session_id: SESSION_A)

        assert_equal "100002", current[:patient_dfn]
        assert_equal "100002", ContextBroker.current(session_id: SESSION_A)[:patient_dfn]
      end

      # =====================================================================
      # set_patient — patient switch and no-op
      # =====================================================================

      test "switching to a different patient clears the encounter" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        current = ContextBroker.set_patient("100003", session_id: SESSION_A)

        assert_equal({ patient_dfn: "100003", visit_ien: nil }, current)
      end

      test "setting the same patient again is a no-op and keeps the encounter" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        current = ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_equal({ patient_dfn: "100001", visit_ien: "5001" }, current)
        assert_empty events
      end

      test "set_patient returns the new current hash" do
        assert_equal({ patient_dfn: "100001", visit_ien: nil },
                     ContextBroker.set_patient("100001", session_id: SESSION_A))
      end

      # =====================================================================
      # set_encounter
      # =====================================================================

      test "set_encounter rejects non-digit visit_ien" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_raises(ArgumentError) { ContextBroker.set_encounter("enc-x", session_id: SESSION_A) }
        assert_raises(ArgumentError) { ContextBroker.set_encounter(nil, session_id: SESSION_A) }
      end

      test "set_encounter without a patient raises NoPatientContext and publishes nothing" do
        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        assert_raises(ContextBroker::NoPatientContext) do
          ContextBroker.set_encounter("5001", session_id: SESSION_A)
        end
        assert_empty events
      end

      test "set_encounter after clear raises NoPatientContext" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.clear(session_id: SESSION_A)

        assert_raises(ContextBroker::NoPatientContext) do
          ContextBroker.set_encounter("5001", session_id: SESSION_A)
        end
      end

      test "setting the same encounter again is a no-op" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        current = ContextBroker.set_encounter("5001", session_id: SESSION_A)

        assert_equal({ patient_dfn: "100001", visit_ien: "5001" }, current)
        assert_empty events
      end

      test "set_encounter returns the new current hash" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_equal({ patient_dfn: "100001", visit_ien: "5002" },
                     ContextBroker.set_encounter("5002", session_id: SESSION_A))
      end

      # =====================================================================
      # current — isolation
      # =====================================================================

      test "unknown session returns empty context" do
        assert_equal({ patient_dfn: nil, visit_ien: nil },
                     ContextBroker.current(session_id: "sess-synthetic-unknown"))
      end

      test "contexts for different sessions are isolated" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)
        ContextBroker.set_patient("100004", session_id: SESSION_B)

        assert_equal({ patient_dfn: "100001", visit_ien: "5001" }, ContextBroker.current(session_id: SESSION_A))
        assert_equal({ patient_dfn: "100004", visit_ien: nil }, ContextBroker.current(session_id: SESSION_B))
      end

      # =====================================================================
      # clear
      # =====================================================================

      test "clear publishes :cleared when a context existed" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        ContextBroker.clear(session_id: SESSION_A)

        assert_equal({ patient_dfn: nil, visit_ien: nil }, ContextBroker.current(session_id: SESSION_A))
        assert_equal 1, events.size
        assert_equal :cleared, events.first.type
      end

      test "clear on an empty session publishes nothing" do
        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        ContextBroker.clear(session_id: SESSION_A)

        assert_empty events
      end

      # =====================================================================
      # subscribe
      # =====================================================================

      test "subscribe requires a block, channel, and non-blank session_id" do
        assert_raises(ArgumentError) { ContextBroker.subscribe(SESSION_A, channel: "x") }
        assert_raises(ArgumentError) { ContextBroker.subscribe(SESSION_A, channel: "") { |_| } }
        assert_raises(ArgumentError) { ContextBroker.subscribe(SESSION_A, channel: nil) { |_| } }
        assert_raises(ArgumentError) { ContextBroker.subscribe("", channel: "x") { |_| } }
      end

      test "unsubscribe stops delivery" do
        events = []
        sub = subscribe_for_test(SESSION_A, channel: "panel") { |c| events << c }

        ContextBroker.set_patient("100001", session_id: SESSION_A)
        assert_equal 1, events.size

        sub.unsubscribe
        ContextBroker.set_patient("100005", session_id: SESSION_A)
        assert_equal 1, events.size
      end

      test "subscribers only receive events for their own session" do
        a_events = []
        b_events = []
        subscribe_for_test(SESSION_A, channel: "panel-a") { |c| a_events << c }
        subscribe_for_test(SESSION_B, channel: "panel-b") { |c| b_events << c }

        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_equal 1, a_events.size
        assert_empty b_events
      end

      test "change objects carry type, values, previous values, and monotonic sequence" do
        changes = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| changes << c }

        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)
        ContextBroker.set_patient("100006", session_id: SESSION_A)

        assert_equal 3, changes.size
        changes.each do |change|
          assert_respond_to change, :type
          assert_respond_to change, :patient_dfn
          assert_respond_to change, :visit_ien
          assert_respond_to change, :previous_patient_dfn
          assert_respond_to change, :previous_visit_ien
          assert_respond_to change, :sequence
          assert_kind_of Integer, change.sequence
        end

        sequences = changes.map(&:sequence)
        assert_equal sequences.sort, sequences
        assert sequences.all? { |s| s >= 1 }
        assert_equal 1, sequences.first

        patient_change = changes[0]
        assert_equal :patient, patient_change.type
        assert_equal "100001", patient_change.patient_dfn
        assert_nil patient_change.visit_ien
        assert_nil patient_change.previous_patient_dfn
        assert_nil patient_change.previous_visit_ien

        encounter_change = changes[1]
        assert_equal :encounter, encounter_change.type
        assert_equal "5001", encounter_change.visit_ien
        assert_equal "100001", encounter_change.patient_dfn
        assert_nil encounter_change.previous_visit_ien

        switch_change = changes[2]
        assert_equal :patient, switch_change.type
        assert_equal "100006", switch_change.patient_dfn
        assert_nil switch_change.visit_ien
        assert_equal "100001", switch_change.previous_patient_dfn
        assert_equal "5001", switch_change.previous_visit_ien
      end

      test "two subscribers receive the same changes in order for rapid updates" do
        first = []
        second = []
        subscribe_for_test(SESSION_A, channel: "panel-one") { |c| first << c }
        subscribe_for_test(SESSION_A, channel: "panel-two") { |c| second << c }

        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)
        ContextBroker.set_encounter("5002", session_id: SESSION_A)

        assert_equal 3, first.size
        assert_equal first.map(&:sequence), second.map(&:sequence)
        assert_equal first.map(&:type), second.map(&:type)
      end

      test "a subscriber block that raises does not block other subscribers or undo the change" do
        seen = []
        log_output = capture_broker_logs do
          subscribe_for_test(SESSION_A, channel: "broken") { |_c| raise StandardError, "synthetic boom" }
          subscribe_for_test(SESSION_A, channel: "healthy") { |c| seen << c }

          ContextBroker.set_patient("100001", session_id: SESSION_A)
        end

        assert_equal 1, seen.size
        assert_equal({ patient_dfn: "100001", visit_ien: nil }, ContextBroker.current(session_id: SESSION_A))
        refute_empty log_output
        assert_includes log_output, "StandardError"
        refute_includes log_output, "synthetic boom"
      end

      test "sequence continues after clear and is never reused" do
        sequences = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| sequences << c.sequence }

        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.clear(session_id: SESSION_A)
        ContextBroker.set_patient("100007", session_id: SESSION_A)

        assert_equal [ 1, 2, 3 ], sequences
      end

      # =====================================================================
      # persistence — session id digest only
      # =====================================================================

      test "persisted session context rows never store the raw session id" do
        ContextBroker.set_patient("100001", session_id: STORAGE_PROBE_SESSION)
        ContextBroker.set_encounter("5001", session_id: STORAGE_PROBE_SESSION)

        SessionContext.find_each do |row|
          row.attributes.each_value do |value|
            next if value.nil?

            refute_includes value.to_s, STORAGE_PROBE_SESSION
          end
        end
      end

      # =====================================================================
      # authorize_write!
      # =====================================================================

      test "authorize_write! returns true for current patient with nil visit_ien" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        count_before = AuditEvent.count

        assert ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100001")
        assert_equal count_before, AuditEvent.count
      end

      test "authorize_write! returns true for current patient and visit" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        assert ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100001", visit_ien: "5001")
      end

      test "authorize_write! raises ContextMismatch with no context and writes one security audit" do
        count_before = AuditEvent.count

        assert_raises(ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100001")
        end

        assert_equal count_before + 1, AuditEvent.count
        assert_rejection_audit(patient_dfn: "100001", raw_session: SESSION_A)
      end

      test "authorize_write! rejects wrong patient and wrong visit with an audit row each" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        [
          { patient_dfn: "100008", visit_ien: nil, entity_dfn: "100008" },
          { patient_dfn: "100001", visit_ien: "5009", entity_dfn: "100001" }
        ].each do |case_def|
          AuditEvent.delete_all

          assert_raises(ContextBroker::ContextMismatch) do
            ContextBroker.authorize_write!(session_id: SESSION_A,
                                           patient_dfn: case_def[:patient_dfn],
                                           visit_ien: case_def[:visit_ien])
          end
          assert_equal 1, AuditEvent.count
          assert_rejection_audit(patient_dfn: case_def[:entity_dfn], raw_session: SESSION_A)
        end
      end

      test "authorize_write! rejects a visit-scoped write when no encounter is current" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_raises(ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100001", visit_ien: "5001")
        end
        assert_equal 1, AuditEvent.count
        assert_rejection_audit(patient_dfn: "100001", raw_session: SESSION_A)
      end

      test "authorize_write! rejects blank patient_dfn" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_raises(ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "", visit_ien: nil)
        end
        assert_equal 1, AuditEvent.count
        assert_rejection_audit(patient_dfn: nil, raw_session: SESSION_A)
      end

      test "authorize_write! with blank session_id raises and does not return true" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_raises(ArgumentError, ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: nil, patient_dfn: "100001")
        end
        assert_raises(ArgumentError, ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: "", patient_dfn: "100001")
        end
      end

      test "authorize_write! reads shared persisted state not in-process memory" do
        SessionContext.delete_all
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        row = SessionContext.sole
        row.update_columns(patient_dfn: "100010", visit_ien: nil)

        assert_raises(ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100001")
        end
        assert_equal({ patient_dfn: "100010", visit_ien: nil }, ContextBroker.current(session_id: SESSION_A))
      end

      test "rejected authorize_write! audit rows never include the raw session id" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_raises(ContextBroker::ContextMismatch) do
          ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100099")
        end

        AuditEvent.find_each do |event|
          event.attributes.each_value do |value|
            next if value.nil?

            refute_includes value.to_s, SESSION_A
          end
        end
      end

      # =====================================================================
      # mutations inside a joinable caller transaction (fail closed)
      # =====================================================================

      test "set_patient inside a joinable transaction raises TransactionOpen and changes nothing" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }
        before = ContextBroker.current(session_id: SESSION_A)

        assert_raises(ContextBroker::TransactionOpen) do
          SessionContext.transaction do
            ContextBroker.set_patient("100099", session_id: SESSION_A)
          end
        end

        assert_equal before, ContextBroker.current(session_id: SESSION_A)
        assert_empty events
      end

      test "set_encounter and clear inside a joinable transaction raise TransactionOpen" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_raises(ContextBroker::TransactionOpen) do
          SessionContext.transaction { ContextBroker.set_encounter("5001", session_id: SESSION_A) }
        end
        assert_equal({ patient_dfn: "100001", visit_ien: nil }, ContextBroker.current(session_id: SESSION_A))

        ContextBroker.set_encounter("5001", session_id: SESSION_A)
        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }

        assert_raises(ContextBroker::TransactionOpen) do
          SessionContext.transaction { ContextBroker.clear(session_id: SESSION_A) }
        end

        assert_equal({ patient_dfn: "100001", visit_ien: "5001" }, ContextBroker.current(session_id: SESSION_A))
        assert_empty events
      end

      test "set_patient inside a non-joinable caller transaction raises TransactionOpen and changes nothing" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)

        events = []
        subscribe_for_test(SESSION_A, channel: "witness") { |c| events << c }
        before = ContextBroker.current(session_id: SESSION_A)

        assert_raises(ContextBroker::TransactionOpen) do
          SessionContext.transaction(joinable: false) do
            ContextBroker.set_patient("100099", session_id: SESSION_A)
          end
        end

        assert_equal before, ContextBroker.current(session_id: SESSION_A)
        assert_empty events
      end

      test "current and authorize_write! remain callable inside a joinable transaction" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        ContextBroker.set_encounter("5001", session_id: SESSION_A)
        count_before = AuditEvent.count

        SessionContext.transaction do
          assert_equal({ patient_dfn: "100001", visit_ien: "5001" },
                       ContextBroker.current(session_id: SESSION_A))
          assert ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100001", visit_ien: "5001")
        end

        assert_equal count_before, AuditEvent.count
      end

      # =====================================================================
      # re-entrancy — subscribers see changes in sequence order (scenario A)
      # =====================================================================

      test "re-entrant subscriber callbacks still deliver sequence order to every subscriber" do
        witness = []
        subscribe_for_test(SESSION_A, channel: "nested") do |change|
          ContextBroker.set_encounter("5001", session_id: SESSION_A) if change.type == :patient
        end
        subscribe_for_test(SESSION_A, channel: "witness") { |c| witness << [ c.type, c.sequence ] }

        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_equal [ [ :patient, 1 ], [ :encounter, 2 ] ], witness
      end

      test "throw past the broker redelivers skipped changes on the next mutation without duplicates" do
        threw_once = false
        subscribe_for_test(SESSION_A, channel: "one") do |change|
          next unless change.type == :patient && !threw_once

          threw_once = true
          ContextBroker.set_encounter("5001", session_id: SESSION_A)
          throw :halt
        end
        witness = []
        subscribe_for_test(SESSION_A, channel: "two") { |c| witness << [ c.type, c.sequence ] }

        catch(:halt) do
          ContextBroker.set_patient("100001", session_id: SESSION_A)
        end

        ContextBroker.set_patient("100002", session_id: SESSION_A)

        assert_equal [ [ :patient, 1 ], [ :encounter, 2 ], [ :patient, 3 ] ], witness
        assert_equal witness.map(&:last), witness.map(&:last).uniq
      end

      test "a subscriber raising a non-StandardError redelivers on the next mutation without duplicate delivery" do
        interrupted_once = false
        one_sequences = []
        subscribe_for_test(SESSION_A, channel: "one") do |change|
          one_sequences << change.sequence
          next unless change.sequence == 1 && !interrupted_once

          interrupted_once = true
          raise Interrupt
        end
        two_sequences = []
        subscribe_for_test(SESSION_A, channel: "two") { |c| two_sequences << c.sequence }

        assert_raises(Interrupt) do
          ContextBroker.set_patient("100001", session_id: SESSION_A)
        end

        ContextBroker.set_patient("100002", session_id: SESSION_A)

        assert_equal [ 1, 2 ], two_sequences
        assert_equal [ 1, 2 ], two_sequences.uniq
        assert_equal 1, one_sequences.count(1)
        assert_equal [ 1, 2 ], one_sequences
      end

      # =====================================================================
      # unsubscribe handles
      # =====================================================================

      test "unsubscribing one handle leaves an identical proc subscribed on another handle" do
        events = []
        handler = ->(change) { events << change }
        first = subscribe_for_test(SESSION_A, channel: "panel-a", &handler)
        subscribe_for_test(SESSION_A, channel: "panel-b", &handler)

        first.unsubscribe
        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_equal 1, events.size
      end

      test "a subscription removed during delivery does not receive that change" do
        late_events = []
        late_subscription = nil
        subscribe_for_test(SESSION_A, channel: "early") do |_change|
          late_subscription.unsubscribe
        end
        late_subscription = subscribe_for_test(SESSION_A, channel: "late") { |c| late_events << c }

        ContextBroker.set_patient("100001", session_id: SESSION_A)

        assert_empty late_events
      end

      # =====================================================================
      # authorize_write! when rejection audit fails
      # =====================================================================

      test "authorize_write! raises ContextMismatch even when rejection audit write fails" do
        ContextBroker.set_patient("100001", session_id: SESSION_A)
        restore = install_singleton_method(AuditEvent, :create_detached!) { |*| raise StandardError, "audit store down" }

        log_output = capture_broker_logs do
          assert_raises(ContextBroker::ContextMismatch) do
            ContextBroker.authorize_write!(session_id: SESSION_A, patient_dfn: "100099")
          end
        end

        refute_empty log_output
        assert_includes log_output, "StandardError"
        refute_includes log_output, "audit store down"
      ensure
        restore&.call
      end

      private

      def subscribe_for_test(session_id, channel:, &block)
        subscription = ContextBroker.subscribe(session_id, channel:, &block)
        @test_subscriptions << subscription
        subscription
      end

      def capture_broker_logs
        io = StringIO.new
        logger = ActiveSupport::Logger.new(io)
        rails_was = Rails.logger
        Rails.logger = logger
        yield
        io.string
      ensure
        Rails.logger = rails_was
      end

      def assert_rejection_audit(patient_dfn:, raw_session:)
        event = AuditEvent.order(:id).last
        assert_equal "security", event.event_type
        assert_equal "C", event.action
        assert_equal "4", event.outcome
        assert_equal "Patient", event.entity_type
        if patient_dfn.nil?
          assert_nil event.entity_identifier
        else
          assert_equal patient_dfn, event.entity_identifier
        end
        assert_match(/outside the current context/i, event.outcome_desc.to_s)
        event.attributes.each_value do |value|
          next if value.nil?

          refute_includes value.to_s, raw_session
        end
      end
    end
  end
end
