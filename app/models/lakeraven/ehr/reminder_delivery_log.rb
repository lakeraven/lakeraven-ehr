# frozen_string_literal: true

module Lakeraven
  module EHR
    class ReminderDeliveryLog < ApplicationRecord
      self.table_name = "lakeraven_ehr_reminder_delivery_logs"
      UNIQUE_INDEX = "idx_ehr_reminder_logs_appt_starts_stage"

      def readonly? = persisted?

      def self.claim!(appointment_id:, starts_at:, channel:)
        insert(row(appointment_id, starts_at, channel, "attempt", "attempted"),
               unique_by: UNIQUE_INDEX, returning: [ :id ]).rows.size == 1
      end

      def self.append_result!(appointment_id:, starts_at:, channel:, outcome:)
        insert(row(appointment_id, starts_at, channel, "result", outcome), unique_by: UNIQUE_INDEX)
      end

      def self.row(appointment_id, starts_at, channel, stage, outcome)
        { appointment_id: appointment_id, starts_at: starts_at, channel: channel.to_s,
          stage: stage, outcome: outcome.to_s, created_at: Time.current }
      end
      private_class_method :row
    end
  end
end
