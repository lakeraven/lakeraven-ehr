# frozen_string_literal: true

require "monitor"

module Lakeraven
  module EHR
    # The open patient and encounter for one clinician session (#306).
    #
    # Every process shares one database row per session, keyed by a SHA-256
    # hex digest of the session id (never the id). `current` and
    # `authorize_write!` read that row on every call. The broker keeps no
    # copy of the context in memory.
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

      Change = Data.define(
        :type,
        :patient_dfn,
        :visit_ien,
        :previous_patient_dfn,
        :previous_visit_ien,
        :sequence
      )

      # In-process delivery only. One monitor around the committed change and
      # the subscriber calls keeps one process's updates in order. Re-entrant
      # so a subscriber may call back into the broker.
      DELIVERY_LOCK = Monitor.new
      REGISTRY_LOCK = Mutex.new
      SUBSCRIBERS = {}
      DIGITS = /\A\d+\z/
      REJECTION_LEAD = "Write rejected: outside the current context"

      class Subscription
        def initialize(on_unsubscribe)
          @on_unsubscribe = on_unsubscribe
          @mutex = Mutex.new
          @done = false
        end

        def unsubscribe
          @mutex.synchronize do
            return if @done

            @done = true
            @on_unsubscribe.call
          end
        end
      end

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

        def authorize_write!(session_id:, patient_dfn:, visit_ien: nil)
          require_session!(session_id)
          row = read_row(session_id)
          return true if write_allowed?(row, patient_dfn, visit_ien)

          reject_write!(patient_dfn, mismatch_reason(row, patient_dfn))
        end

        private

        # Lock the session row, compare, and commit before anyone in this
        # process is told. Delivery stays inside the monitor and outside the
        # transaction, so a subscriber cannot roll the change back or observe
        # a neighbor's update first.
        def mutate(session_id)
          digest = SessionContext.digest(session_id)
          current_values = nil
          DELIVERY_LOCK.synchronize do
            change = nil
            current_values = SessionContext.transaction do
              row = locked_row(digest)
              change = yield row
              snapshot(row)
            end
            deliver(digest, change)
          end
          current_values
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

        def deliver(digest, change)
          return if change.nil?

          subscribers(digest).each { |subscriber| notify(subscriber, change) }
        end

        def notify(subscriber, change)
          subscriber.call(change)
        rescue StandardError => e
          Rails.logger.error("[context] subscriber failed: #{e.class.name}")
        end

        def subscribers(digest)
          REGISTRY_LOCK.synchronize { Array(SUBSCRIBERS[digest]).dup }
        end

        # The lambda is built here, not in `subscribe`, so the closure does
        # not keep the raw session id alive.
        def remember(digest, block)
          register(digest, block)
          Subscription.new(-> { unregister(digest, block) })
        end

        def register(digest, block)
          REGISTRY_LOCK.synchronize { (SUBSCRIBERS[digest] ||= []) << block }
        end

        def unregister(digest, block)
          REGISTRY_LOCK.synchronize do
            list = SUBSCRIBERS[digest]
            return unless list

            list.delete(block)
            SUBSCRIBERS.delete(digest) if list.empty?
          end
        end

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
