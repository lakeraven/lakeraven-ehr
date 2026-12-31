# frozen_string_literal: true

require_relative "../../test/support/appointment_reminders_test_helper"

module AppointmentRemindersStepHelpers
  include AppointmentRemindersTestHelper
end

World(AppointmentRemindersStepHelpers)

Before("@appointment_reminders") do
  save_reminder_configuration
  clear_reminder_delivery_logs
  @reminder_resources = [ synthetic_resource ]
  @reminder_appointments = [ synthetic_appointment ]
  @reminder_rpc_error = nil
  install_reminder_adapters
  @reminder_log_io = StringIO.new
  @reminder_log_previous = Rails.logger
  Rails.logger = ActiveSupport::Logger.new(@reminder_log_io)
end

After("@appointment_reminders") do
  @scheduling_stub_restore&.call
  @scheduling_stub_restore = nil
  Rails.logger = @reminder_log_previous if @reminder_log_previous
  restore_reminder_configuration
  clear_reminder_delivery_logs
  @reminder_log_io = nil
  @reminder_log_previous = nil
end

def install_scheduling_stubs!
  if @reminder_rpc_error
    err = @reminder_rpc_error
    resources = @reminder_resources
    restore_resources = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :resources) { |*| resources }
    restore_appointments = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :appointments) { |**| raise err }
    @scheduling_stub_restore = lambda {
      restore_appointments&.call
      restore_resources&.call
    }
  else
    resources = @reminder_resources
    listed = @reminder_appointments
    restore_resources = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :resources) { |*| resources }
    restore_appointments = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :appointments) { |**| listed.map(&:dup) }
    @scheduling_stub_restore = lambda {
      restore_appointments&.call
      restore_resources&.call
    }
  end
end

Given("reminder site {string} has lead time {int} hours") do |site_id, hours|
  sites = (Lakeraven::EHR.configuration.reminder_sites || {}).dup
  sites[site_id] = {
    name: site_id,
    phone: AppointmentRemindersTestHelper::CLINIC_PHONE,
    lead_hours: hours,
    resource_ids: [ AppointmentRemindersTestHelper::RESOURCE_ID ]
  }
  Lakeraven::EHR.configuration.reminder_sites = sites
end

Given("reminder site {string} has no lead time configured") do |site_id|
  sites = (Lakeraven::EHR.configuration.reminder_sites || {}).dup
  sites[site_id] = {
    name: site_id,
    phone: AppointmentRemindersTestHelper::CLINIC_PHONE,
    lead_hours: nil,
    resource_ids: [ AppointmentRemindersTestHelper::RESOURCE_ID ]
  }
  Lakeraven::EHR.configuration.reminder_sites = sites
end

Given("synthetic patient {string} is booked at {int}-{int}-{int} {int}:{int}") do |_name, year, month, day, hour, minute|
  @reminder_appointments = [
    synthetic_appointment(start_time: Time.new(year, month, day, hour, minute))
  ]
end

Given("the test preference source gives that patient the fake text channel") do
  install_reminder_adapters
end

Given("the site clock reads {int}-{int}-{int} {int}:{int}") do |year, month, day, hour, minute|
  set_site_clock(Time.new(year, month, day, hour, minute))
end

Given("the booked appointment is cancelled") do
  @reminder_appointments = [ synthetic_appointment(cancelled: true) ]
end

Given("scheduling appointments for site {string} raise an RPC error mentioning patient {string}") do |_site, patient_name|
  @reminder_rpc_error = RpmsRpc::Client::RpcError.new("gateway broke for #{patient_name}")
end

When("the appointment reminder job runs for site {string}") do |site_id|
  install_scheduling_stubs!
  run_reminder_job(site_id)
end

When("the appointment reminder job runs twice for site {string}") do |site_id|
  install_scheduling_stubs!
  2.times { run_reminder_job(site_id) }
end

Then("exactly one reminder delivery was recorded") do
  deliveries = reminder_adapter.deliveries
  assert_equal 1, deliveries.length, "expected one adapter delivery, got #{deliveries.inspect}"
end

Then("no reminder deliveries were recorded") do
  adapter = Lakeraven::EHR.configuration.reminder_delivery
  count = adapter.respond_to?(:deliveries) ? adapter.deliveries.length : 0
  assert_equal 0, count, "expected no adapter deliveries, got #{count}"
end

Then("the reminder message names the clinic, date, time, and clinic phone only") do
  delivery = reminder_adapter.deliveries.first
  assert delivery, "expected a delivery"
  assert_equal AppointmentRemindersTestHelper::TEMPLATE_ID, delivery[:template_id]
  assert_equal expected_variables(clinic_name: AppointmentRemindersTestHelper::SITE_EXAMPLE), delivery[:variables]
  assert_equal :text, delivery[:channel]
  assert_equal AppointmentRemindersTestHelper::PATIENT_TEXT, delivery[:address]
  assert_delivery_free_of_phi(delivery)
end

Then("no reminder delivery log rows exist") do
  assert_equal 0, Lakeraven::EHR::ReminderDeliveryLog.count
end

Then("the reminder error log names site {string} and the RPC error class") do |site_id|
  log = @reminder_log_io.string
  assert_includes log, site_id
  assert_includes log, "RpcError"
end

Then("the reminder error log does not contain {string}") do |forbidden|
  refute_includes @reminder_log_io.string, forbidden
end
