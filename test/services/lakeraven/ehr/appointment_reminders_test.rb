# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/appointment_reminders_test_helper"

module Lakeraven
  module EHR
    class AppointmentRemindersTest < ActiveSupport::TestCase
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

      test "sends one reminder inside the lead window with exact template variables" do
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end

        assert_equal 1, reminder_adapter.deliveries.length
        delivery = reminder_adapter.deliveries.first
        assert_equal :text, delivery[:channel]
        assert_equal PATIENT_TEXT, delivery[:address]
        assert_equal TEMPLATE_ID, delivery[:template_id]
        assert_equal expected_variables, delivery[:variables]
        assert_delivery_free_of_phi(delivery)
      end

      test "a second run sends nothing new" do
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
          run_reminders
        end
        assert_equal 1, reminder_adapter.deliveries.length
      end

      test "pre-inserted attempt row prevents delivery" do
        ReminderDeliveryLog.create!(
          appointment_id: APPOINTMENT_ID,
          starts_at: STARTS_AT_LABEL,
          channel: "text",
          stage: "attempt",
          outcome: "attempted"
        )
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
        assert_equal 1, ReminderDeliveryLog.where(stage: "attempt").count
      end

      %i[cancelled no_show walk_in].each do |flag|
        test "skips appointments marked #{flag}" do
          with_scheduling_reminder_stubs(
            resources: [ synthetic_resource ],
            appointments: [ synthetic_appointment(flag => true) ]
          ) { run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_equal 0, ReminderDeliveryLog.count
        end
      end

      test "skips checked-in appointments" do
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(checkin_time: APPOINTMENT_START) ]
        ) { run_reminders }
        assert_empty reminder_adapter.deliveries
      end

      test "skips checked-out appointments" do
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(checkout_time: APPOINTMENT_START + 900) ]
        ) { run_reminders }
        assert_empty reminder_adapter.deliveries
      end

      test "skips appointments that start at or before the site clock" do
        set_site_clock(APPOINTMENT_START)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
      end

      test "skips appointments beyond the lead window" do
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(start_time: WINDOW_ANCHOR + 25.hours) ]
        ) { run_reminders }
        assert_empty reminder_adapter.deliveries
      end

      test "rescheduled appointment receives a reminder for the new time and none for the old" do
        new_start = Time.new(2027, 2, 3, 9, 30)
        listing = [ synthetic_appointment(start_time: new_start) ]

        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: listing) { run_reminders }

        assert_equal 1, reminder_adapter.deliveries.length
        assert_equal expected_variables.merge(time: "09:30"), reminder_adapter.deliveries.first[:variables]
        assert ReminderDeliveryLog.exists?(starts_at: "2027-02-03T09:30", stage: "attempt")
        refute ReminderDeliveryLog.exists?(starts_at: STARTS_AT_LABEL)
      end

      test "rescheduled listing after first reminder sends exactly one more for the new time" do
        rescheduled_start = Time.new(2027, 2, 3, 9, 30)
        listings = [ synthetic_appointment ]

        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: listings) do
          run_reminders
          listings.replace([ synthetic_appointment(start_time: rescheduled_start) ])
          run_reminders
        end

        assert_equal 2, reminder_adapter.deliveries.length
        times = reminder_adapter.deliveries.map { |d| d[:variables][:time] }
        assert_equal %w[09:00 09:30], times
      end

      test "reminds appointment starting exactly lead_hours after the site clock" do
        exact_start = WINDOW_ANCHOR + 24.hours
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(start_time: exact_start, end_time: exact_start + 15.minutes) ]
        ) { run_reminders }

        assert_equal 1, reminder_adapter.deliveries.length
      end

      test "skips appointment starting one minute after the lead window" do
        beyond_start = WINDOW_ANCHOR + 24.hours + 1.minute
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(start_time: beyond_start, end_time: beyond_start + 15.minutes) ]
        ) { run_reminders }

        assert_empty reminder_adapter.deliveries
      end

      test "writes attempt before delivery and result after a sent answer" do
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        attempt = ReminderDeliveryLog.find_by!(stage: "attempt")
        result = ReminderDeliveryLog.find_by!(stage: "result")
        assert attempt.created_at <= result.created_at
        assert_equal "attempted", attempt.outcome
        assert_equal "sent", result.outcome
        assert_equal "text", attempt.channel
      end

      test "refused and failed outcomes are not retried on the next run" do
        Lakeraven::EHR.configuration.reminder_delivery =
          ReminderDelivery::FakeAdapter.new(answer: :refused)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
          run_reminders
        end
        assert_equal 1, reminder_adapter.deliveries.length
        assert_equal "refused", ReminderDeliveryLog.find_by!(stage: "result").outcome
      end

      [ nil, 0, -1, "24" ].each do |bad_lead|
        test "site with lead_hours #{bad_lead.inspect} sends nothing" do
          install_example_clinic_site(lead_hours: bad_lead)
          with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
            run_reminders
          end
          assert_empty reminder_adapter.deliveries
        end
      end

      %i[name phone].each do |field|
        test "site with blank #{field} sends nothing" do
          install_example_clinic_site(field => "  ")
          with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
            run_reminders
          end
          assert_empty reminder_adapter.deliveries
        end
      end

      test "site with empty resource_ids sends nothing" do
        install_example_clinic_site(resource_ids: [])
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
      end

      test "unknown site id sends nothing" do
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders("NO SUCH SITE")
        end
        assert_empty reminder_adapter.deliveries
      end

      test "reminder_delivery nil sends nothing and writes no log row" do
        Lakeraven::EHR.configuration.reminder_delivery = nil
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_equal 0, ReminderDeliveryLog.count
      end

      test "reminder_preference_source nil sends nothing" do
        Lakeraven::EHR.configuration.reminder_preference_source = nil
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
        assert_equal 0, ReminderDeliveryLog.count
      end

      test "unknown preference channel writes no log row" do
        Lakeraven::EHR.configuration.reminder_preference_source =
          ReminderPreferences::InMemory.new(PATIENT_DFN => { channel: :pager, address: "505-555-0199" })
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
        assert_equal 0, ReminderDeliveryLog.count
      end

      test "blank preference address writes no log row" do
        Lakeraven::EHR.configuration.reminder_preference_source =
          ReminderPreferences::InMemory.new(PATIENT_DFN => { channel: :text, address: "" })
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
        assert_equal 0, ReminderDeliveryLog.count
      end

      test "preference source raising skips that appointment while others proceed" do
        other = synthetic_appointment(id: 5_002, patient_dfn: 880_202, patient_name: "BROOK,ALEX")
        source = Object.new
        source.define_singleton_method(:for) do |dfn|
          raise StandardError, "prefs unavailable" if dfn.to_i == PATIENT_DFN
          { channel: :email, address: "alex@example.test" }
        end
        Lakeraven::EHR.configuration.reminder_preference_source = source
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment, other ]) do
          run_reminders
        end
        assert_equal 1, reminder_adapter.deliveries.length
        assert_equal :email, reminder_adapter.deliveries.first[:channel]
        assert_equal 0, ReminderDeliveryLog.where(appointment_id: APPOINTMENT_ID).count
        assert_equal 2, ReminderDeliveryLog.where(appointment_id: 5_002).count
      end

      test "configured resource id missing from gateway list is ignored" do
        install_example_clinic_site(resource_ids: [ RESOURCE_ID, 999 ])
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_equal 1, reminder_adapter.deliveries.length
      end

      test "gateway error on any resource sends nothing for the site and writes no log row" do
        second = synthetic_resource(id: 999, name: "SECOND RESOURCE")
        install_example_clinic_site(resource_ids: [ RESOURCE_ID, 999 ])
        primary = synthetic_resource
        resource_rows = [ primary, second ]
        second_name = second[:name]
        patient_name = PATIENT_NAME
        listed = [ synthetic_appointment ]
        restore_resources = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :resources) { |*| resource_rows }
        restore_appointments = StubHelpers.install_singleton_method(RpmsRpc::Scheduling, :appointments) do |resource:, **|
          raise RpmsRpc::Client::RpcError, "failed for #{patient_name}" if resource == second_name

          listed
        end
        log_io = capture_reminder_log { |_| run_reminders }
        assert_empty reminder_adapter.deliveries
        assert_equal 0, ReminderDeliveryLog.count
        assert_includes log_io.string, SITE_EXAMPLE
        assert_includes log_io.string, "RpcError"
        refute_includes log_io.string, PATIENT_NAME
        refute_includes log_io.string, "failed for"
      ensure
        restore_appointments&.call
        restore_resources&.call
      end

      test "site clock reader raising sends nothing and logs without patient data" do
        Lakeraven::EHR::SiteTime.reader = -> { raise IOError, "clock down #{PATIENT_NAME}" }
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_equal 0, ReminderDeliveryLog.count
          assert_includes log_io.string, SITE_EXAMPLE
          refute_includes log_io.string, PATIENT_NAME
        end
      end

      test "site clock reader returning a non-Time sends nothing and logs it" do
        Lakeraven::EHR::SiteTime.reader = -> { "2027-02-02T10:00:00" }
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_includes log_io.string, SITE_EXAMPLE
        end
      end

      test "adapter raising records failed result and still processes other appointments" do
        broken = Class.new do
          def initialize
            @calls = 0
            @deliveries = []
          end

          attr_reader :deliveries

          def deliver(**kwargs)
            @calls += 1
            @deliveries << kwargs
            raise StandardError, "carrier down" if @calls == 1

            :sent
          end
        end.new
        Lakeraven::EHR.configuration.reminder_delivery = broken
        other = synthetic_appointment(id: 5_002, patient_dfn: 880_202)
        prefs = {
          PATIENT_DFN => { channel: :text, address: PATIENT_TEXT },
          880_202 => { channel: :text, address: "505-555-0155" }
        }
        Lakeraven::EHR.configuration.reminder_preference_source = ReminderPreferences::InMemory.new(prefs)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment, other ]) do
          run_reminders
        end
        assert_equal 2, broken.deliveries.length
        assert_equal "failed", ReminderDeliveryLog.find_by!(appointment_id: APPOINTMENT_ID, stage: "result").outcome
        assert_equal "sent", ReminderDeliveryLog.find_by!(appointment_id: 5_002, stage: "result").outcome
      end

      test "adapter answer outside sent failed refused records failed" do
        weird = Class.new do
          def deliver(**kwargs)
            @deliveries = [ kwargs ]
            :queued
          end

          attr_reader :deliveries
        end.new
        Lakeraven::EHR.configuration.reminder_delivery = weird
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          run_reminders
        end
        assert_equal "failed", ReminderDeliveryLog.find_by!(stage: "result").outcome
      end

      test "invalid string lead_hours logs lead_hours" do
        install_example_clinic_site(lead_hours: "24")
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_reminder_logs_contain(log_io, "lead_hours")
        end
      end

      test "blank site name logs name" do
        install_example_clinic_site(name: "  ")
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_reminder_logs_contain(log_io, "name")
        end
      end

      test "blank site phone logs phone" do
        install_example_clinic_site(phone: "  ")
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_reminder_logs_contain(log_io, "phone")
        end
      end

      test "empty resource_ids logs resource_ids" do
        install_example_clinic_site(resource_ids: [])
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_reminder_logs_contain(log_io, "resource_ids")
        end
      end

      test "nil reminder_delivery logs reminder_delivery" do
        Lakeraven::EHR.configuration.reminder_delivery = nil
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_equal 0, ReminderDeliveryLog.count
          assert_reminder_logs_contain(log_io, "reminder_delivery")
        end
      end

      test "nil reminder_preference_source logs reminder_preference_source" do
        Lakeraven::EHR.configuration.reminder_preference_source = nil
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_equal 0, ReminderDeliveryLog.count
          assert_reminder_logs_contain(log_io, "reminder_preference_source")
        end
      end

      test "unknown site id logs not configured" do
        unknown = "NO SUCH SITE"
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders(unknown) }
          assert_empty reminder_adapter.deliveries
          assert_reminder_logs_contain(log_io, "not configured", site_id: unknown)
        end
      end

      [ [ "101" ], [ 101, "102" ] ].each do |bad_resource_ids|
        test "non-integer resource_ids #{bad_resource_ids.inspect} sends nothing and logs resource_ids" do
          install_example_clinic_site(resource_ids: bad_resource_ids)
          with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
            log_io = capture_reminder_log { |_| run_reminders }
            assert_empty reminder_adapter.deliveries
            assert_reminder_logs_contain(log_io, "resource_ids")
          end
        end
      end

      test "gateway missing configured resource id logs id while other reminders still send" do
        missing_id = 999
        install_example_clinic_site(resource_ids: [ RESOURCE_ID, missing_id ])
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_equal 1, reminder_adapter.deliveries.length
          assert_reminder_logs_contain(log_io, missing_id.to_s)
        end
      end

      test "gateway missing all configured resource ids sends nothing and logs the ids" do
        missing_ids = [ 888, 999 ]
        install_example_clinic_site(resource_ids: missing_ids)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          missing_ids.each { |id| assert_reminder_logs_contain(log_io, id.to_s) }
        end
      end

      test "appointment id zero sends nothing and writes no log row" do
        install_preference_source_for_any_dfn
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(id: 0) ]
        ) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
        assert_equal 0, ReminderDeliveryLog.count
      end

      test "patient_dfn zero sends nothing and writes no log row" do
        install_preference_source_for_any_dfn
        with_scheduling_reminder_stubs(
          resources: [ synthetic_resource ],
          appointments: [ synthetic_appointment(patient_dfn: 0) ]
        ) do
          run_reminders
        end
        assert_empty reminder_adapter.deliveries
        assert_equal 0, ReminderDeliveryLog.count
      end

      test "failed delivery answer logs appointment id and outcome" do
        Lakeraven::EHR.configuration.reminder_delivery =
          Lakeraven::EHR::ReminderDelivery::FakeAdapter.new(answer: :failed)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_equal 1, reminder_adapter.deliveries.length
          assert_reminder_logs_contain(log_io, APPOINTMENT_ID.to_s)
          assert_includes log_io.string, "failed"
        end
      end

      test "refused delivery answer logs appointment id and outcome" do
        Lakeraven::EHR.configuration.reminder_delivery =
          Lakeraven::EHR::ReminderDelivery::FakeAdapter.new(answer: :refused)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_equal 1, reminder_adapter.deliveries.length
          assert_reminder_logs_contain(log_io, APPOINTMENT_ID.to_s)
          assert_includes log_io.string, "refused"
        end
      end

      test "adapter raising logs appointment id and failed without exception message" do
        broken = Class.new do
          def deliver(**_kwargs)
            raise StandardError, "carrier down"
          end
        end.new
        Lakeraven::EHR.configuration.reminder_delivery = broken
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_reminder_logs_contain(log_io, APPOINTMENT_ID.to_s)
          assert_includes log_io.string, "failed"
          refute_includes log_io.string, "carrier down"
        end
      end

      test "unknown preference channel logs appointment id and channel without address or patient data" do
        secret_address = "505-555-0199"
        Lakeraven::EHR.configuration.reminder_preference_source =
          ReminderPreferences::InMemory.new(PATIENT_DFN => { channel: :sms, address: secret_address })
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_equal 0, ReminderDeliveryLog.count
          assert_appointment_reminder_issue_line(log_io, issue: "channel", secret: secret_address)
        end
      end

      test "blank preference address logs appointment id and address without address or patient data" do
        Lakeraven::EHR.configuration.reminder_preference_source =
          ReminderPreferences::InMemory.new(PATIENT_DFN => { channel: :text, address: "" })
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_equal 0, ReminderDeliveryLog.count
          assert_appointment_reminder_issue_line(log_io, issue: "address", secret: PATIENT_TEXT)
        end
      end

      test "nil preference logs nothing about that appointment" do
        install_reminder_adapters(preference_for: nil)
        with_scheduling_reminder_stubs(resources: [ synthetic_resource ], appointments: [ synthetic_appointment ]) do
          log_io = capture_reminder_log { |_| run_reminders }
          assert_empty reminder_adapter.deliveries
          assert_equal 0, ReminderDeliveryLog.count
          appointment_lines = log_lines(log_io).grep(/\[appointment_reminders\]/).grep(/#{APPOINTMENT_ID}/)
          assert_empty appointment_lines
          refute_includes log_io.string, PATIENT_NAME
          refute_includes log_io.string, PATIENT_DFN.to_s
          refute_includes log_io.string, PATIENT_TEXT
        end
      end

      private

      def install_preference_source_for_any_dfn
        source = Object.new
        source.define_singleton_method(:for) { |_| { channel: :text, address: PATIENT_TEXT } }
        Lakeraven::EHR.configuration.reminder_preference_source = source
      end

      def assert_reminder_logs_contain(io, substring, site_id: SITE_EXAMPLE)
        lines = log_lines(io).grep(/\[appointment_reminders\]/)
        assert lines.any?, "expected [appointment_reminders] log lines, got: #{io.string.inspect}"
        assert_includes io.string, substring
        assert_reminder_logs_safe(io, site_id: site_id)
      end

      def assert_reminder_logs_safe(io, site_id: SITE_EXAMPLE)
        lines = log_lines(io).grep(/\[appointment_reminders\]/)
        lines.each do |line|
          assert_includes line, site_id
          refute_includes line, PATIENT_NAME
          refute_includes line, PATIENT_DFN.to_s
          refute_includes line, PATIENT_TEXT
        end
      end

      def assert_appointment_reminder_issue_line(io, issue:, secret:)
        lines = log_lines(io).grep(/\[appointment_reminders\]/)
        line = lines.find { |l| l.include?(APPOINTMENT_ID.to_s) && l.include?(issue) }
        assert line, "expected [appointment_reminders] line with appointment #{APPOINTMENT_ID} and #{issue}, got: #{lines.inspect}"
        assert_reminder_logs_safe(io)
        refute_includes line, secret
        refute_includes line, PATIENT_NAME
        refute_includes line, PATIENT_DFN.to_s
      end
    end
  end
end
