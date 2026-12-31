# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/appointment_reminders_test_helper"

module Lakeraven
  module EHR
    class ReminderDeliveryLogTest < ActiveSupport::TestCase
      def attempt_attrs(overrides = {})
        {
          appointment_id: AppointmentRemindersTestHelper::APPOINTMENT_ID,
          starts_at: AppointmentRemindersTestHelper::STARTS_AT_LABEL,
          channel: "text",
          stage: "attempt",
          outcome: "attempted"
        }.merge(overrides)
      end

      def result_attrs(overrides = {})
        attempt_attrs(stage: "result", outcome: "sent").merge(overrides)
      end

      setup do
        ReminderDeliveryLog.delete_all if ReminderDeliveryLog.table_exists?
      end

      teardown do
        # Model may be absent (red-before-green); setup already errors once—do not raise again here.
        if defined?(ReminderDeliveryLog)
          ReminderDeliveryLog.delete_all if ReminderDeliveryLog.table_exists?
        end
      end

      test "persists attempt and result rows with expected columns" do
        attempt = ReminderDeliveryLog.create!(attempt_attrs)
        result = ReminderDeliveryLog.create!(result_attrs)

        assert attempt.persisted?
        assert result.persisted?
        assert_equal "attempt", attempt.stage
        assert_equal "attempted", attempt.outcome
        assert_equal "result", result.stage
        assert_equal "sent", result.outcome
        assert attempt.created_at.present?
        refute_includes ReminderDeliveryLog.column_names, "patient_dfn"
        refute_includes ReminderDeliveryLog.column_names, "patient_name"
      end

      test "unique index on appointment_id, starts_at, and stage rejects duplicate attempt" do
        ReminderDeliveryLog.create!(attempt_attrs)
        assert_raises(ActiveRecord::RecordNotUnique) do
          ReminderDeliveryLog.create!(attempt_attrs.merge(channel: "email"))
        end
      end

      test "unique index rejects a duplicate result row for the same appointment and starts_at" do
        ReminderDeliveryLog.create!(attempt_attrs)
        ReminderDeliveryLog.create!(result_attrs)
        assert_raises(ActiveRecord::RecordNotUnique) do
          ReminderDeliveryLog.create!(result_attrs.merge(outcome: "failed"))
        end
      end

      test "persisted rows cannot be updated or destroyed" do
        row = ReminderDeliveryLog.create!(attempt_attrs)
        assert_raises(ActiveRecord::ReadOnlyRecord) { row.update!(outcome: "sent") }
        assert_raises(ActiveRecord::ReadOnlyRecord) { row.destroy! }
        row.reload
        assert_equal "attempted", row.outcome
      end

      test "persisted row raises ReadOnlyRecord on delete" do
        row = ReminderDeliveryLog.create!(attempt_attrs)
        assert_raises(ActiveRecord::ReadOnlyRecord) { row.delete }
        row.reload
        assert row.persisted?
      end
    end
  end
end
