# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ContextBrokerConcurrencyTest < ActiveSupport::TestCase
      SESSION_CONCURRENT = "sess-synthetic-concurrent"
      SESSION_LOCKED = "sess-synthetic-row-locked"
      SESSION_FREE = "sess-synthetic-row-free"
      SESSION_REENTRANT = "sess-synthetic-reentrant-thread"
      SESSION_TXN_GUARD = "sess-synthetic-txn-guard"
      SESSION_KILLED_DRAINER = "sess-synthetic-killed-drainer"

      self.use_transactional_tests = false

      setup do
        @test_subscriptions = []
        @test_session_ids = []
      end

      teardown do
        @test_subscriptions&.each(&:unsubscribe)
        @test_subscriptions&.clear
        @test_session_ids&.each { |session_id| cleanup_session!(session_id) }
        @test_session_ids&.clear
      end

      test "eight concurrent set_patient calls produce sequences 1 through 8 once each" do
        track_session!(SESSION_CONCURRENT)
        cleanup_session!(SESSION_CONCURRENT)

        expected_dfns = (1..8).map { |n| format("%06d", 200_000 + n) }
        recorded = []
        record_lock = Mutex.new
        subscribe_for_test(SESSION_CONCURRENT, channel: "witness") do |change|
          record_lock.synchronize { recorded << [ change.sequence, change.patient_dfn ] }
        end

        ready = Queue.new
        go = Queue.new
        threads = (1..8).map do |n|
          Thread.new do
            ready << true
            go.pop
            begin
              ContextBroker.set_patient(format("%06d", 200_000 + n), session_id: SESSION_CONCURRENT)
            ensure
              ActiveRecord::Base.connection_handler.clear_active_connections!
            end
          end
        end
        8.times do
          assert ready.pop(timeout: 5), "worker thread did not signal ready in time (possible connection pool exhaustion)"
        end
        8.times { go << true }

        threads.each do |thread|
          assert thread.join(5), "thread did not finish within 5 seconds (possible deadlock)"
        end

        recorded_sequences = recorded.map(&:first)
        recorded_dfns = recorded.map(&:last)

        assert_equal (1..8).to_a, recorded_sequences
        assert_equal 8, recorded_sequences.uniq.size
        assert_equal expected_dfns, recorded_dfns.uniq.sort
        patient_dfn_at_sequence_8 = recorded.find { |sequence, _| sequence == 8 }.last
        assert_equal patient_dfn_at_sequence_8, ContextBroker.current(session_id: SESSION_CONCURRENT)[:patient_dfn]
      end

      test "locking one session row does not stall mutations on a different session" do
        track_session!(SESSION_LOCKED)
        track_session!(SESSION_FREE)
        cleanup_session!(SESSION_LOCKED)
        cleanup_session!(SESSION_FREE)

        acquired = Queue.new
        release = Queue.new # signaled from ensure so the holder always exits
        holder = nil
        blocked = nil

        holder = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            SessionContext.transaction do
              digest = SessionContext.digest(SESSION_LOCKED)
              SessionContext.lock.find_by(session_digest: digest) ||
                SessionContext.create!(session_digest: digest)
              SessionContext.lock.find_by!(session_digest: digest)
              acquired << true
              release.pop(timeout: 5)
            end
          end
        ensure
          ActiveRecord::Base.connection_handler.clear_active_connections!
        end

        assert acquired.pop(timeout: 5), "holder thread did not acquire the row lock in time"

        blocked = Thread.new do
          begin
            ContextBroker.set_patient("300002", session_id: SESSION_LOCKED)
          ensure
            ActiveRecord::Base.connection_handler.clear_active_connections!
          end
        end

        blocked_wait_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1
        until Process.clock_gettime(Process::CLOCK_MONOTONIC) >= blocked_wait_deadline
          break if blocked.status == "sleep"

          sleep 0.01
        end
        sleep 0.3 if blocked.status != "sleep"

        finished_free = false
        worker = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            ContextBroker.set_patient("300001", session_id: SESSION_FREE)
            finished_free = true
          end
        ensure
          ActiveRecord::Base.connection_handler.clear_active_connections!
        end

        assert worker.join(2), "set_patient on a different session stalled (process-wide lock held across row lock)"
        assert finished_free
      ensure
        release << true if release
        assert holder.join(5), "holder thread did not release in time" if holder
        assert blocked.join(5), "blocked set_patient on locked session did not finish in time" if blocked
        assert_equal "300002", ContextBroker.current(session_id: SESSION_LOCKED)[:patient_dfn] if blocked
      end

      test "a subscriber that sets encounter on another thread does not deadlock and keeps sequence order" do
        track_session!(SESSION_REENTRANT)
        cleanup_session!(SESSION_REENTRANT)

        witness = []
        witness_lock = Mutex.new
        subscribe_for_test(SESSION_REENTRANT, channel: "nested") do |_change|
          nested = Thread.new { ContextBroker.set_encounter("5001", session_id: SESSION_REENTRANT) }
          assert nested.join(5), "nested broker call deadlocked"
        end
        subscribe_for_test(SESSION_REENTRANT, channel: "witness") do |change|
          witness_lock.synchronize { witness << [ change.type, change.sequence ] }
        end

        ContextBroker.set_patient("100001", session_id: SESSION_REENTRANT)

        assert_equal [ [ :patient, 1 ], [ :encounter, 2 ] ], witness
      end

      test "killing the delivering thread redelivers queued changes on the next mutation without duplicates" do
        track_session!(SESSION_KILLED_DRAINER)
        cleanup_session!(SESSION_KILLED_DRAINER)

        entered = Queue.new
        release = Queue.new
        slow_first_call = true
        subscribe_for_test(SESSION_KILLED_DRAINER, channel: "slow") do |_change|
          next unless slow_first_call

          slow_first_call = false
          entered << true
          assert release.pop(timeout: 5), "main thread did not release slow subscriber in time"
        end

        recorded = []
        record_lock = Mutex.new
        subscribe_for_test(SESSION_KILLED_DRAINER, channel: "recorder") do |change|
          record_lock.synchronize { recorded << change.sequence }
        end

        drainer = Thread.new do
          ContextBroker.set_patient("100001", session_id: SESSION_KILLED_DRAINER)
        ensure
          ActiveRecord::Base.connection_handler.clear_active_connections!
        end

        assert entered.pop(timeout: 5), "slow subscriber did not enter before timeout"

        ContextBroker.set_patient("100002", session_id: SESSION_KILLED_DRAINER)

        drainer.kill
        assert drainer.join(5), "killed drainer thread did not finish within 5 seconds"

        ContextBroker.set_encounter("5001", session_id: SESSION_KILLED_DRAINER)

        assert_equal [ 1, 2, 3 ], recorded
        assert_equal 3, recorded.uniq.size
      end

      test "set_patient inside SessionContext.transaction raises TransactionOpen and leaves the row unchanged" do
        track_session!(SESSION_TXN_GUARD)
        cleanup_session!(SESSION_TXN_GUARD)
        ContextBroker.set_patient("100001", session_id: SESSION_TXN_GUARD)

        digest = SessionContext.digest(SESSION_TXN_GUARD)
        row_before = SessionContext.find_by!(session_digest: digest).attributes.slice("patient_dfn", "visit_ien", "sequence")

        assert_raises(ContextBroker::TransactionOpen) do
          SessionContext.transaction do
            ContextBroker.set_patient("100002", session_id: SESSION_TXN_GUARD)
          end
        end

        row_after = SessionContext.find_by!(session_digest: digest).attributes.slice("patient_dfn", "visit_ien", "sequence")
        assert_equal row_before, row_after
      end

      private

      def track_session!(session_id)
        (@test_session_ids ||= []) << session_id
      end

      def cleanup_session!(session_id)
        digest = SessionContext.digest(session_id)
        SessionContext.where(session_digest: digest).delete_all
      end

      def subscribe_for_test(session_id, channel:, &block)
        subscription = ContextBroker.subscribe(session_id, channel:, &block)
        @test_subscriptions << subscription
        subscription
      end
    end
  end
end
