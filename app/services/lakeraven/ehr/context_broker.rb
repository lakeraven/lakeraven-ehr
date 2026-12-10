# frozen_string_literal: true

module Lakeraven
  module EHR
    # The open patient and encounter for one clinician session (#306).
    #
    # Every process shares one database row per session, keyed by a SHA-256
    # hex digest of the session id (never the id). `current` and
    # `authorize_write!` read that row on every call. The open chart is not
    # served from memory.
    #
    # `authorize_write!` is a point-in-time check. A context switch after it
    # returns is not seen by a write already authorized. `visit_ien: nil`
    # means a patient-level write: the open encounter is not compared.
    #
    # Mutations fail closed on a caller transaction. When
    # `SessionContext.connection.transaction_open?` and that transaction is
    # joinable (`current_transaction.joinable?`), the mutation raises
    # `TransactionOpen` before it locks, writes, or publishes. The
    # transactional-test wrapper's transaction is not joinable, so it does
    # not trip the guard. `current` and `authorize_write!` stay callable
    # inside a caller transaction. `mutate` then commits in its own
    # `SessionContext.transaction` and only afterwards publishes, so a
    # subscriber cannot be told about a change that later rolls back, and a
    # rolled-back call cannot reuse a sequence.
    #
    # Locking is per session, never process-wide. A registry mutex only
    # creates and retires the in-process session record. That record's
    # commit mutex is held only around the database transaction (row lock,
    # compare, update, commit) and the append of the committed Change onto
    # that session's pending queue. The append is inside the same mutex,
    # immediately after commit, so the queue stays in sequence order.
    # Subscriber calls run outside every lock.
    #
    # One thread at a time drains a session, in queue order. After
    # appending, the caller tries to become that drainer. If a drainer is
    # already active — this thread, re-entered from a subscriber, or
    # another thread — the caller returns without waiting and the active
    # drainer delivers the change. A mutation may therefore return before
    # its change is delivered, when another thread or an outer frame is
    # already delivering for that session.
    #
    # Subscriptions are handles. The registry stores the Subscription
    # object, not the proc, so unsubscribing one handle leaves an identical
    # proc registered on another. A handle marked inactive during delivery
    # is not called.
    #
    # Not yet wired into controllers. The web surface's existing guard is
    # ClinicianPatientContext. Cross-process push delivery (ActionCable /
    # Redis) is a later slice: subscribers registered here are in-process
    # only, keyed by the session digest.
    #
    # The broker does not verify that a visit belongs to the patient. It
    # records what the caller opened. The RPMS read that proves the link is
    # the caller's job.
    class ContextBroker
      class NoPatientContext < StandardError; end
      class ContextMismatch < StandardError; end

      # Raised when a mutation is attempted inside a joinable caller
      # transaction. Nothing was locked, written, or published.
      class TransactionOpen < StandardError; end

      Change = Data.define(
        :type,
        :patient_dfn,
        :visit_ien,
        :previous_patient_dfn,
        :previous_visit_ien,
        :sequence
      )

      # Identity handle. `unsubscribe` deactivates this object only; an
      # equal proc registered separately is a different handle.
      class Subscription
        def initialize(on_unsubscribe, block)
          @on_unsubscribe = on_unsubscribe
          @block = block
          @mutex = Mutex.new
          @active = true
        end

        def active?
          @mutex.synchronize { @active }
        end

        def notify(change)
          @block.call(change)
        end

        def unsubscribe
          @mutex.synchronize do
            return unless @active

            @active = false
          end
          @on_unsubscribe.call
        end
      end

      # In-process record for one session digest.
      #
      # `commit_mutex` is held only around the database transaction and the
      # append onto `pending`. `state_mutex` guards `pending`, `subscribers`,
      # and `draining`. Lock order is registry, then `commit_mutex`, then
      # `state_mutex`. Never the reverse, and never either mutex while
      # calling a subscriber.
      #
      # `pins` counts mutations that have resolved this object and not yet
      # finished. It is changed only while the registry mutex is held.
      # Retirement holds the registry mutex and `state_mutex`, and deletes
      # only when the pin count, the subscriber list, the queue, and the
      # drainer are all clear, so a mutation that already holds the object
      # cannot lose it.
      class SessionState
        attr_reader :commit_mutex, :state_mutex, :pending, :subscribers
        attr_accessor :pins, :draining

        def initialize
          @commit_mutex = Mutex.new
          @state_mutex = Mutex.new
          @pending = []
          @subscribers = []
          @pins = 0
          @draining = false
        end
      end

      REGISTRY = Mutex.new
      SESSIONS = {}
      private_constant :REGISTRY, :SESSIONS, :SessionState

      DIGITS = /\A\d+\z/
      REJECTION_LEAD = "Write rejected: outside the current context"

      class << self
        def set_patient(dfn, session_id:)
          require_session!(session_id)
          patient = digits!(dfn)
          mutate(session_id) { |row| assign_patient(row, patient) }
        end

        def set_encounter(visit_ien, session_id:)
          require_session!(session_id)
          visit = digits!(visit_ien)
          mutate(session_id) { |row| assign_encounter(row, visit) }
        end

        def current(session_id:)
          require_session!(session_id)
          snapshot(read_row(session_id))
        end

        def clear(session_id:)
          require_session!(session_id)
          mutate(session_id) { |row| assign_clear(row) }
        end

        def subscribe(session_id, channel:, &block)
          require_session!(session_id)
          require_channel!(channel)
          require_block!(block)
          remember(SessionContext.digest(session_id), block)
        end

        # Point-in-time. The decision uses the row read on this call. A
        # context switch after it returns is not seen by a write already
        # authorized. `visit_ien: nil` is a patient-level write.
        def authorize_write!(session_id:, patient_dfn:, visit_ien: nil)
          require_session!(session_id)
          row = read_row(session_id)
          return true if write_allowed?(row, patient_dfn, visit_ien)

          reject_write!(patient_dfn, mismatch_reason(row, patient_dfn))
        end

        private

        # Commit under the session mutex, append the committed Change there
        # too, then deliver outside every lock. A caller whose transaction
        # is joinable is refused before any of that.
        def mutate(session_id)
          refuse_joinable_transaction!
          digest = SessionContext.digest(session_id)
          state = pin_session(digest)
          begin
            current_values = commit_and_enqueue(state, digest) { |row| yield row }
            drain(state)
            current_values
          ensure
            unpin_session(digest, state)
          end
        end

        def refuse_joinable_transaction!
          connection = SessionContext.connection
          return unless connection.transaction_open?
          return unless connection.current_transaction.joinable?

          raise TransactionOpen
        end

        def pin_session(digest)
          REGISTRY.synchronize do
            state = (SESSIONS[digest] ||= SessionState.new)
            state.pins += 1
            state
          end
        end

        def unpin_session(digest, state)
          REGISTRY.synchronize do
            state.state_mutex.synchronize do
              state.pins -= 1
              retire_if_idle(digest, state)
            end
          end
        end

        # Caller holds the registry mutex and `state.state_mutex`.
        def retire_if_idle(digest, state)
          return unless SESSIONS[digest].equal?(state)
          return unless state.pins.zero?
          return if state.draining
          return unless state.pending.empty? && state.subscribers.empty?

          SESSIONS.delete(digest)
        end

        def commit_and_enqueue(state, digest)
          change = nil
          state.commit_mutex.synchronize do
            current_values = SessionContext.transaction do
              row = locked_row(digest)
              change = yield row
              snapshot(row)
            end
            enqueue_committed(state, change)
            current_values
          end
        end

        # Called with `commit_mutex` held, after the transaction returned,
        # so the queue order matches commit order.
        def enqueue_committed(state, change)
          return if change.nil?

          state.state_mutex.synchronize { state.pending << change }
        end

        def locked_row(digest)
          held = SessionContext.lock.find_by(session_digest: digest)
          return held if held

          insert_row(digest)
          SessionContext.lock.find_by!(session_digest: digest)
        end

        # The unique index is the race. A savepoint keeps the loser's
        # RecordNotUnique from aborting the outer transaction, so the
        # re-read can take the winner's row.
        def insert_row(digest)
          SessionContext.transaction(requires_new: true) do
            SessionContext.create!(session_digest: digest)
          end
        rescue ActiveRecord::RecordNotUnique
          nil
        end

        def assign_patient(row, patient)
          return if row.patient_dfn == patient

          write_change(row, :patient, patient, nil)
        end

        def assign_encounter(row, visit)
          raise NoPatientContext if row.patient_dfn.blank?
          return if row.visit_ien == visit

          write_change(row, :encounter, row.patient_dfn, visit)
        end

        def assign_clear(row)
          return if row.patient_dfn.blank? && row.visit_ien.blank?

          write_change(row, :cleared, nil, nil)
        end

        def write_change(row, type, patient, visit)
          previous_patient = row.patient_dfn
          previous_visit = row.visit_ien
          row.update!(patient_dfn: patient, visit_ien: visit, sequence: row.sequence + 1)
          change_for(type, row, previous_patient, previous_visit)
        end

        def change_for(type, row, previous_patient, previous_visit)
          Change.new(
            type: type,
            patient_dfn: row.patient_dfn,
            visit_ien: row.visit_ien,
            previous_patient_dfn: previous_patient,
            previous_visit_ien: previous_visit,
            sequence: row.sequence
          )
        end

        def read_row(session_id)
          digest = SessionContext.digest(session_id)
          SessionContext.uncached { SessionContext.find_by(session_digest: digest) }
        end

        def snapshot(row)
          { patient_dfn: row&.patient_dfn, visit_ien: row&.visit_ien }
        end

        # Does not wait. If a drainer is already active — including this
        # thread, re-entered, or another thread that would otherwise be
        # blocked waiting for it — return and let that drainer deliver.
        def drain(state)
          return unless become_drainer?(state)

          drain_claimed(state)
        end

        def become_drainer?(state)
          state.state_mutex.synchronize do
            next false if state.draining

            state.draining = true
            true
          end
        end

        # Pops and delivers outside every lock. `StandardError` from a
        # subscriber is logged by class and skipped.
        #
        # A non-StandardError propagates. The ensure still clears the
        # drainer flag, and the changes left on the queue are drained by
        # the next mutation's drainer rather than by this frame.
        def drain_claimed(state)
          loop do
            error = nil
            begin
              dispatch_pending(state)
            rescue Exception => error
              raise
            ensure
              # Re-check under the state mutex. A change appended after the
              # last pop and before the flag drops must not be stranded.
              # After a non-StandardError, drop the flag and stop.
              again = finish_drain(state, resume: error.nil?)
            end
            break unless again
          end
        end

        def dispatch_pending(state)
          loop do
            change = pop_change(state)
            break if change.nil?

            deliver_change(state, change)
          end
        end

        def pop_change(state)
          state.state_mutex.synchronize { state.pending.shift }
        end

        def finish_drain(state, resume:)
          state.state_mutex.synchronize do
            if resume && !state.pending.empty?
              state.draining = true
              true
            else
              state.draining = false
              false
            end
          end
        end

        def deliver_change(state, change)
          current_subscribers(state).each do |subscription|
            next unless subscription.active?

            notify_subscriber(subscription, change)
          end
        end

        def current_subscribers(state)
          state.state_mutex.synchronize { state.subscribers.dup }
        end

        def notify_subscriber(subscription, change)
          subscription.notify(change)
        rescue StandardError => e
          Rails.logger.error("[context] subscriber failed: #{e.class.name}")
        end

        # The lambda is built here, not in `subscribe`, so the closure does
        # not keep the raw session id alive.
        def remember(digest, block)
          subscription = nil
          REGISTRY.synchronize do
            state = (SESSIONS[digest] ||= SessionState.new)
            subscription = Subscription.new(-> { remove_subscription(digest, subscription) }, block)
            state.state_mutex.synchronize { state.subscribers << subscription }
          end
          subscription
        end

        def remove_subscription(digest, subscription)
          REGISTRY.synchronize do
            state = SESSIONS[digest]
            next unless state

            state.state_mutex.synchronize do
              state.subscribers.delete(subscription)
              retire_if_idle(digest, state)
            end
          end
        end

        # `visit_ien: nil` is a patient-level write and does not require an
        # encounter. Any other visit must be the one currently open.
        def write_allowed?(row, patient_dfn, visit_ien)
          patient = row&.patient_dfn
          return false if patient.blank? || patient_dfn.to_s != patient

          visit_ien.nil? || visit_matches?(row, visit_ien)
        end

        def visit_matches?(row, visit_ien)
          row.visit_ien.present? && visit_ien.to_s == row.visit_ien
        end

        def mismatch_reason(row, patient_dfn)
          return "no patient context" if row&.patient_dfn.blank?
          return "different patient" if patient_dfn.to_s != row.patient_dfn
          return "no encounter" if row.visit_ien.blank?

          "different encounter"
        end

        def reject_write!(patient_dfn, reason)
          write_rejection(patient_dfn, reason)
          raise ContextMismatch
        end

        def write_rejection(patient_dfn, reason)
          AuditEvent.create_detached!(rejection_attributes(patient_dfn, reason))
        rescue StandardError => e
          Rails.logger.error("[context] rejection audit failed: #{e.class.name}")
        end

        def rejection_attributes(patient_dfn, reason)
          audit_actor.merge(
            event_type: "security",
            action: "C",
            outcome: "4",
            entity_type: "Patient",
            entity_identifier: identifier_for(patient_dfn),
            outcome_desc: "#{REJECTION_LEAD} (#{reason})"
          )
        end

        def audit_actor
          AuditContext.agent_attributes.merge(
            agent_network_address: AuditContext.network_address,
            tenant_identifier: AuditContext.tenant_identifier,
            facility_identifier: AuditContext.facility_identifier
          )
        end

        def identifier_for(value)
          text = value.to_s
          DIGITS.match?(text) ? text : nil
        end

        def require_session!(session_id)
          raise ArgumentError, "session_id is required" if session_id.blank?
        end

        def require_channel!(channel)
          raise ArgumentError, "channel is required" if channel.blank?
        end

        def require_block!(block)
          raise ArgumentError, "block is required" unless block
        end

        def digits!(value)
          text = value.to_s
          raise ArgumentError, "digits required" unless DIGITS.match?(text)

          text
        end
      end
    end
  end
end
