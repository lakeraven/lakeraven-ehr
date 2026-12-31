# frozen_string_literal: true

# Synthetic fixtures and stubs for appointment reminder specs (no PHI).
module AppointmentRemindersTestHelper
  SITE_EXAMPLE = "EXAMPLE CLINIC"
  SITE_OTHER = "EXAMPLE OTHER CLINIC"

  PATIENT_DFN = 880_101
  PATIENT_NAME = "RIVER,MORGAN"
  APPOINTMENT_ID = 5_001
  APPOINTMENT_START = Time.new(2027, 2, 3, 9, 0)
  STARTS_AT_LABEL = "2027-02-03T09:00"
  WINDOW_ANCHOR = Time.new(2027, 2, 2, 10, 0)

  CLINIC_PHONE = "505-555-0100"
  PATIENT_TEXT = "505-555-0142"
  RESOURCE_ID = 101
  RESOURCE_NAME = "DR SMITH,PRIMARY CARE"
  TEMPLATE_ID = "appointment_reminder"

  REMINDER_CONFIG_KEYS = %i[reminder_sites reminder_delivery reminder_preference_source].freeze

  def expected_variables(clinic_name: SITE_EXAMPLE, clinic_phone: CLINIC_PHONE)
    {
      clinic_name: clinic_name,
      date: "2027-02-03",
      time: "09:00",
      clinic_phone: clinic_phone
    }
  end

  def save_reminder_configuration
    config = Lakeraven::EHR.configuration
    @saved_reminder_configuration = REMINDER_CONFIG_KEYS.index_with { |key| config.send(key) }
    @saved_site_time_reader = Lakeraven::EHR::SiteTime.reader
  end

  def restore_reminder_configuration
    if @saved_reminder_configuration
      config = Lakeraven::EHR.configuration
      @saved_reminder_configuration.each { |key, value| config.send("#{key}=", value) }
      @saved_reminder_configuration = nil
    end
    Lakeraven::EHR::SiteTime.reader = @saved_site_time_reader if instance_variable_defined?(:@saved_site_time_reader)
  end

  def clear_reminder_delivery_logs
    return unless defined?(Lakeraven::EHR::ReminderDeliveryLog)
    return unless Lakeraven::EHR::ReminderDeliveryLog.table_exists?

    Lakeraven::EHR::ReminderDeliveryLog.delete_all
  end

  def install_example_clinic_site(lead_hours: 24, name: SITE_EXAMPLE, phone: CLINIC_PHONE, resource_ids: [ RESOURCE_ID ])
    Lakeraven::EHR.configuration.reminder_sites = {
      SITE_EXAMPLE => {
        name: name,
        phone: phone,
        lead_hours: lead_hours,
        resource_ids: resource_ids
      }
    }
  end

  def install_reminder_adapters(preference_for: PATIENT_DFN, channel: :text, address: PATIENT_TEXT, answer: :sent)
    Lakeraven::EHR.configuration.reminder_delivery =
      Lakeraven::EHR::ReminderDelivery::FakeAdapter.new(answer: answer)
    prefs = preference_for.nil? ? {} : { preference_for => { channel: channel, address: address } }
    Lakeraven::EHR.configuration.reminder_preference_source =
      Lakeraven::EHR::ReminderPreferences::InMemory.new(prefs)
  end

  def set_site_clock(time)
    Lakeraven::EHR::SiteTime.reader = -> { time }
  end

  def synthetic_resource(overrides = {})
    {
      id: RESOURCE_ID,
      name: RESOURCE_NAME,
      inactive: false,
      time_scale: 15,
      hospital_location_id: 6,
      view: true,
      overbook: true,
      modify_schedule: true,
      modify_appointments: true
    }.merge(overrides)
  end

  def synthetic_appointment(overrides = {})
    {
      id: APPOINTMENT_ID,
      start_time: APPOINTMENT_START,
      end_time: Time.new(2027, 2, 3, 9, 15),
      patient_dfn: PATIENT_DFN,
      patient_name: PATIENT_NAME,
      resource: RESOURCE_NAME,
      cancelled: false,
      no_show: false,
      walk_in: false,
      checkin_time: nil,
      checkout_time: nil,
      note: "SYNTHETIC NOTE — not for reminders",
      hrn: "880101",
      access_type_id: 0
    }.merge(overrides)
  end

  # Stub RpmsRpc::Scheduling.resources and .appointments for reminder reads.
  def with_scheduling_reminder_stubs(resources:, appointments:)
    listed = Array(appointments)
    resource_rows = Array(resources)
    restore_resources = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :resources) { |*| resource_rows }
    restore_appointments = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :appointments) { |**| listed.map(&:dup) }
    yield
  ensure
    restore_appointments&.call
    restore_resources&.call
  end

  def with_appointments_stub(&body)
    restore = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :appointments, &body)
    yield
  ensure
    restore&.call
  end

  def reminder_adapter
    Lakeraven::EHR.configuration.reminder_delivery
  end

  def run_reminder_job(site_id = SITE_EXAMPLE)
    Lakeraven::EHR::AppointmentReminderJob.perform_now(site_id)
  end

  def run_reminders(site_id = SITE_EXAMPLE)
    Lakeraven::EHR::AppointmentReminders.run(site_id)
  end

  def capture_reminder_log
    io = StringIO.new
    previous = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    yield io
    io
  ensure
    Rails.logger = previous
  end

  def assert_delivery_free_of_phi(delivery)
    payload = delivery.to_json
    refute_includes payload, PATIENT_NAME
    refute_includes payload, PATIENT_DFN.to_s
    refute_includes payload, RESOURCE_NAME
    refute_includes payload, "SYNTHETIC NOTE"
    refute_includes payload, "hrn"
    assert_equal %i[channel address template_id variables].sort, delivery.keys.sort
    assert_equal TEMPLATE_ID, delivery[:template_id]
    assert_equal %i[clinic_name date time clinic_phone].sort, delivery[:variables].keys.sort
  end

  def log_lines(io)
    io.string.lines.map(&:strip).reject(&:empty?)
  end
end
