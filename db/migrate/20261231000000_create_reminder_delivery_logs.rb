# frozen_string_literal: true

class CreateReminderDeliveryLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :lakeraven_ehr_reminder_delivery_logs do |t|
      t.integer :appointment_id, null: false
      t.string :starts_at, null: false
      t.string :channel, null: false
      t.string :stage, null: false
      t.string :outcome, null: false
      t.datetime :created_at, null: false
    end
    add_index :lakeraven_ehr_reminder_delivery_logs, %i[appointment_id starts_at stage],
              unique: true, name: "idx_ehr_reminder_logs_appt_starts_stage"
  end
end
