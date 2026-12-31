# frozen_string_literal: true

module Lakeraven
  module EHR
    class AppointmentReminders
      CHANNELS = %w[text email voice].freeze
      ANSWERS = %i[sent failed refused].freeze

      def self.run(site_id) = new(site_id).run

      def initialize(site_id)
        @site_id = site_id
      end

      def run
        site = configured_site or return
        now = site_clock or return
        rows = read_all(site, now) or return
        rows.each { |row| remind(site, now, row) }
      end

      private

      def configured_site
        cfg = EHR.configuration
        return unless cfg.reminder_delivery && cfg.reminder_preference_source

        site = cfg.reminder_sites.is_a?(Hash) ? cfg.reminder_sites[@site_id] : nil
        valid_site?(site) ? site : nil
      end

      def valid_site?(site)
        site.is_a?(Hash) && site[:lead_hours].is_a?(Integer) && site[:lead_hours].positive? &&
          present?(site[:name]) && present?(site[:phone]) &&
          site[:resource_ids].is_a?(Array) && site[:resource_ids].any?
      end

      def present?(value) = !value.to_s.strip.empty?

      def site_clock
        time = SiteTime.reader.call
        return time if time.is_a?(Time)

        log_site(TypeError)
      rescue StandardError => e
        log_site(e.class)
      end

      def read_all(site, now)
        wanted = site[:resource_ids]
        resources = Array(AppointmentBookingGateway.resources).select { |r| wanted.include?(r[:id]) }
        return if resources.empty?

        horizon = now + (site[:lead_hours] * 3600)
        AppointmentBookingGateway.listed(resources, now.to_date..horizon.to_date)
      rescue StandardError => e
        log_site(e.class)
      end

      def remind(site, now, appt)
        return unless eligible?(appt, now, site[:lead_hours])

        pref = preference_for(appt[:patient_dfn]) or return
        channel = pref[:channel] || pref["channel"]
        address = pref[:address] || pref["address"]
        return unless CHANNELS.include?(channel.to_s) && present?(address)

        send_claimed(site, appt, channel, address)
      rescue StandardError => e
        Rails.logger.error("[appointment_reminders] #{@site_id} #{e.class}")
      end

      def eligible?(appt, now, lead_hours)
        start = appt[:start_time]
        start.is_a?(Time) && start > now && start <= now + (lead_hours * 3600) &&
          !appt[:cancelled] && !appt[:no_show] && !appt[:walk_in] &&
          appt[:checkin_time].nil? && appt[:checkout_time].nil?
      end

      def preference_for(dfn)
        EHR.configuration.reminder_preference_source.for(dfn)
      rescue StandardError => e
        Rails.logger.error("[appointment_reminders] #{@site_id} #{e.class}")
        nil
      end

      def send_claimed(site, appt, channel, address)
        starts_at = appt[:start_time].strftime("%Y-%m-%dT%H:%M")
        return unless ReminderDeliveryLog.claim!(appointment_id: appt[:id], starts_at: starts_at, channel: channel)

        outcome = deliver(site, appt[:start_time], channel, address)
        ReminderDeliveryLog.append_result!(appointment_id: appt[:id], starts_at: starts_at, channel: channel, outcome: outcome)
      end

      def deliver(site, start, channel, address)
        answer = EHR.configuration.reminder_delivery.deliver(
          channel: channel.to_sym, address: address, template_id: "appointment_reminder",
          variables: { clinic_name: site[:name], date: start.strftime("%Y-%m-%d"),
                       time: start.strftime("%H:%M"), clinic_phone: site[:phone] }
        )
        ANSWERS.include?(answer) ? answer.to_s : "failed"
      rescue StandardError
        "failed"
      end

      def log_site(error_class)
        Rails.logger.error("[appointment_reminders] #{@site_id} #{error_class}")
        nil
      end
    end
  end
end
