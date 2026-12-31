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
        return log_site("reminder_delivery") unless cfg.reminder_delivery
        return log_site("reminder_preference_source") unless cfg.reminder_preference_source

        sites = cfg.reminder_sites
        site = sites.is_a?(Hash) ? sites[@site_id] : nil
        return log_site("not configured") unless site.is_a?(Hash)

        reason = site_problem(site)
        reason ? log_site(reason) : site
      end

      def site_problem(site)
        return "lead_hours" unless site[:lead_hours].is_a?(Integer) && site[:lead_hours].positive?
        return "name" unless present?(site[:name])
        return "phone" unless present?(site[:phone])

        "resource_ids" unless usable_resource_ids?(site[:resource_ids])
      end

      def usable_resource_ids?(ids)
        ids.is_a?(Array) && ids.any? && ids.all? { |id| positive_integer?(id) }
      end

      def present?(value) = !value.to_s.strip.empty?

      def positive_integer?(value) = value.is_a?(Integer) && value.positive?

      def site_clock
        time = SiteTime.reader.call
        return time if time.is_a?(Time)

        log_site(TypeError)
      rescue StandardError => e
        log_site(e.class)
      end

      def read_all(site, now)
        wanted = site[:resource_ids]
        listed = Array(AppointmentBookingGateway.resources)
        log_missing_resources(wanted, listed)
        resources = listed.select { |r| wanted.include?(r[:id]) }
        return if resources.empty?

        horizon = now + (site[:lead_hours] * 3600)
        AppointmentBookingGateway.listed(resources, now.to_date..horizon.to_date)
      rescue StandardError => e
        log_site(e.class)
      end

      def log_missing_resources(wanted, listed)
        listed_ids = listed.map { |r| r[:id] }
        wanted.each { |id| log_site("resource #{id} not listed") unless listed_ids.include?(id) }
      end

      def remind(site, now, appt)
        return unless eligible?(appt, now, site[:lead_hours])

        pref = preference_for(appt[:patient_dfn]) or return
        channel = pref[:channel] || pref["channel"]
        address = pref[:address] || pref["address"]
        return log_site("appointment #{appt[:id]} channel") unless CHANNELS.include?(channel.to_s)
        return log_site("appointment #{appt[:id]} address") unless present?(address)

        send_claimed(site, appt, channel, address)
      rescue StandardError => e
        log_site(e.class)
      end

      def eligible?(appt, now, lead_hours)
        start = appt[:start_time]
        positive_integer?(appt[:id]) && positive_integer?(appt[:patient_dfn]) &&
          start.is_a?(Time) && start > now && start <= now + (lead_hours * 3600) &&
          !appt[:cancelled] && !appt[:no_show] && !appt[:walk_in] &&
          appt[:checkin_time].nil? && appt[:checkout_time].nil?
      end

      def preference_for(dfn)
        EHR.configuration.reminder_preference_source.for(dfn)
      rescue StandardError => e
        log_site(e.class)
      end

      def send_claimed(site, appt, channel, address)
        starts_at = appt[:start_time].strftime("%Y-%m-%dT%H:%M")
        return unless ReminderDeliveryLog.claim!(appointment_id: appt[:id], starts_at: starts_at, channel: channel)

        outcome, error_class = deliver(site, appt[:start_time], channel, address)
        log_delivery(appt[:id], outcome, error_class)
        ReminderDeliveryLog.append_result!(appointment_id: appt[:id], starts_at: starts_at, channel: channel, outcome: outcome)
      end

      def deliver(site, start, channel, address)
        answer = EHR.configuration.reminder_delivery.deliver(
          channel: channel.to_sym, address: address, template_id: "appointment_reminder",
          variables: { clinic_name: site[:name], date: start.strftime("%Y-%m-%d"),
                       time: start.strftime("%H:%M"), clinic_phone: site[:phone] }
        )
        [ ANSWERS.include?(answer) ? answer.to_s : "failed", nil ]
      rescue StandardError => e
        [ "failed", e.class ]
      end

      def log_delivery(appointment_id, outcome, error_class)
        return if outcome == "sent"

        detail = error_class ? "#{outcome} #{error_class}" : outcome
        log_site("appointment #{appointment_id} #{detail}")
      end

      def log_site(detail)
        Rails.logger.error("[appointment_reminders] #{@site_id} #{detail}")
        nil
      end
    end
  end
end
