# frozen_string_literal: true

module Lakeraven
  module EHR
    # Hourly per site. The host supplies the RPMS connection this job reads through.
    class AppointmentReminderJob < ApplicationJob
      def perform(site_id)
        AppointmentReminders.run(site_id)
      end
    end
  end
end
