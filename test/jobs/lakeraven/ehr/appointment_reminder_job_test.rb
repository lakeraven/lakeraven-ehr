# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/appointment_reminders_test_helper"

module Lakeraven
  module EHR
    class AppointmentReminderJobTest < ActiveSupport::TestCase
      include AppointmentRemindersTestHelper

      setup do
        save_reminder_configuration
        clear_reminder_delivery_logs
        install_example_clinic_site
        install_reminder_adapters
        set_site_clock(WINDOW_ANCHOR)
      end

      teardown do
        restore_reminder_configuration
        clear_reminder_delivery_logs
      end

      test "perform_now delegates to AppointmentReminders for the site id" do
        called = nil
        singleton = AppointmentReminders.singleton_class
        restore = StubHelpers.install_singleton_method(singleton, :run) { |site_id| called = site_id }
        AppointmentReminderJob.perform_now(SITE_EXAMPLE)
        assert_equal SITE_EXAMPLE, called
      ensure
        restore&.call
      end

      test "perform_now completes when reminders run successfully" do
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          assert_nothing_raised { AppointmentReminderJob.perform_now(SITE_EXAMPLE) }
          assert_equal 1, reminder_adapter.deliveries.length
        end
      end
    end
  end
end