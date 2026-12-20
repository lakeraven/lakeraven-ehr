# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # The patient's released lab results (#1337), read through
    # RpmsRpc::Lab.results. Only a final, released specimen is a result the
    # chart shows. A broker failure, or an answer that is not a list, is not
    # "no results": it raises, so the page can say the results could not be
    # read.
    class LabGatewayTest < ActiveSupport::TestCase
      # Stands in for RpmsRpc::Lab: records each results call and answers
      # what it was given (or calls it, when it is a Proc).
      class FakeLab
        attr_reader :calls

        def initialize(answer)
          @answer = answer
          @calls = []
        end

        def results(dfn, from:, to:)
          @calls << { dfn: dfn, from: from, to: to }
          @answer.respond_to?(:call) ? @answer.call : @answer
        end
      end

      FROM = Date.new(2026, 9, 2)
      TO = Date.new(2026, 12, 1)

      def specimen(collected_at:, released_at:, status: :final, tests: [], area: "CH", text: [])
        { area: area, collected_at: collected_at, specimen_ien: 72, specimen: "SERUM", accession: "CH 1102 1",
          provider: "PROVIDER,TEST", tests: tests, text: text, released_at: released_at, status: status }
      end

      def glucose
        { test_ien: 175, name: "GLUCOSE", value: "182", flag: "H", units: "mg/dL", range: "70-110", loinc: "2345-7" }
      end

      def potassium
        { test_ien: 177, name: "POTASSIUM", value: "4.1", flag: nil, units: "mmol/L", range: "3.5-5.1", loinc: "2823-3" }
      end

      def read(answer, dfn: 3)
        @lab = FakeLab.new(answer)
        LabGateway.released_results(dfn, from: FROM, to: TO, via: @lab)
      end

      test "passes the dfn as a String and the range through to RPMS" do
        read([])

        assert_equal [ { dfn: "3", from: FROM, to: TO } ], @lab.calls
      end

      test "answers LabSpecimens, newest collected first, even when RPMS answers out of order" do
        older = specimen(collected_at: Time.new(2026, 10, 1, 8, 0), released_at: Time.new(2026, 10, 1, 14, 0), tests: [ potassium ])
        newer = specimen(collected_at: Time.new(2026, 11, 2, 8, 0), released_at: Time.new(2026, 11, 2, 15, 0), tests: [ glucose ])

        specimens = read([ older, newer ])

        assert specimens.all?(LabSpecimen)
        assert_equal [ Time.new(2026, 11, 2, 8, 0), Time.new(2026, 10, 1, 8, 0) ], specimens.map(&:collected_at)
      end

      test "a Date collected_at orders with Time ones" do
        dated = specimen(collected_at: Date.new(2026, 11, 20), released_at: Time.new(2026, 11, 21, 9, 0), tests: [ glucose ])
        timed = specimen(collected_at: Time.new(2026, 10, 1, 8, 0), released_at: Time.new(2026, 10, 1, 14, 0), tests: [ potassium ])

        assert_equal [ "2026-11-20", "2026-10-01" ], read([ timed, dated ]).map { |s| s.collected_at.to_date.iso8601 }
      end

      test "a pending specimen is dropped" do
        released = specimen(collected_at: Time.new(2026, 11, 2, 8, 0), released_at: Time.new(2026, 11, 2, 15, 0), tests: [ glucose ])
        pending = specimen(collected_at: Time.new(2026, 11, 20, 8, 0), released_at: nil, status: :pending,
                           tests: [ { test_ien: 97, name: "A1C", value: nil, flag: nil, units: nil, range: nil, loinc: nil } ])

        specimens = read([ pending, released ])

        assert_equal [ [ "GLUCOSE" ] ], specimens.map { |s| s.results.map(&:name) }
      end

      test "a final specimen with no released date is dropped" do
        unreleased = specimen(collected_at: Time.new(2026, 11, 20, 8, 0), released_at: nil, status: :final, tests: [ glucose ])

        assert_equal [], read([ unreleased ])
      end

      test "a released specimen that is not final is dropped" do
        odd = specimen(collected_at: Time.new(2026, 11, 20, 8, 0), released_at: Time.new(2026, 11, 20, 9, 0), status: :pending, tests: [ glucose ])

        assert_equal [], read([ odd ])
      end

      test "maps the specimen and each test" do
        row = specimen(collected_at: Time.new(2026, 11, 2, 8, 0), released_at: Time.new(2026, 11, 2, 15, 0),
                       tests: [ glucose, potassium ], text: [ "Report Released Date/Time: 11/02/2026 3:00 PM" ])

        s = read([ row ]).first

        assert_equal Time.new(2026, 11, 2, 8, 0), s.collected_at
        assert_equal Time.new(2026, 11, 2, 15, 0), s.released_at
        assert_equal "SERUM", s.specimen
        assert_equal "CH 1102 1", s.accession
        assert_equal "CH", s.area
        assert_equal [ "Report Released Date/Time: 11/02/2026 3:00 PM" ], s.report_text
        assert s.results.all?(LabResult)

        g, k = s.results
        assert_equal [ "GLUCOSE", "182", "mg/dL", "70-110", "H", "2345-7" ],
                     [ g.name, g.value, g.units, g.reference_range, g.flag, g.loinc ]
        assert_equal [ "POTASSIUM", "4.1", "mmol/L", "3.5-5.1", nil ],
                     [ k.name, k.value, k.units, k.reference_range, k.flag ]
      end

      test "an absent unit and range stay absent" do
        bare = { test_ien: 300, name: "COMMENT", value: "SEE NOTE", flag: nil, units: nil, range: nil, loinc: nil }
        row = specimen(collected_at: Time.new(2026, 11, 2, 8, 0), released_at: Time.new(2026, 11, 2, 15, 0), tests: [ bare ])

        result = read([ row ]).first.results.first

        assert_nil result.units
        assert_nil result.reference_range
      end

      test "no released specimen in the range is an empty list" do
        assert_equal [], read([])
      end

      test "a broker failure propagates rather than reading as no results" do
        assert LabGateway
        assert_raises(::RpmsRpc::Client::RpcError) do
          read(-> { raise ::RpmsRpc::Client::RpcError, "ORWLRR INTERIMG failed" })
        end
      end

      test "a refusal propagates" do
        assert LabGateway
        assert_raises(::RpmsRpc::Client::RpcRefusedError) do
          read(-> { raise ::RpmsRpc::Client::RpcRefusedError, "refused" })
        end
      end

      # The gateway is resolved before the raise is awaited, so a missing
      # gateway fails these as missing, not as the raise they expect.
      test "a nil answer raises rather than reading as no results" do
        gateway = LabGateway
        assert_raises(StandardError) { gateway.released_results(3, from: FROM, to: TO, via: FakeLab.new(nil)) }
      end

      test "a Hash answer raises rather than reading as no results" do
        gateway = LabGateway
        assert_raises(StandardError) do
          gateway.released_results(3, from: FROM, to: TO, via: FakeLab.new({ area: "CH", tests: [] }))
        end
      end
      # --- the dfn (#1337 review) ---
      #
      # RpmsRpc::Lab.results answers [] for a dfn that is not a positive id,
      # without asking RPMS, so passing one on would read as "no results".

      [ "01", "0", "000", "", " 3", "3x" ].each do |dfn|
        test "a dfn that is not a positive canonical id (#{dfn.inspect}) raises and RPMS is not asked" do
          lab = FakeLab.new([])

          assert_raises(ArgumentError) { LabGateway.released_results(dfn, from: FROM, to: TO, via: lab) }
          assert_empty lab.calls
        end
      end

      test "a nil dfn raises and RPMS is not asked" do
        lab = FakeLab.new([])

        assert_raises(ArgumentError) { LabGateway.released_results(nil, from: FROM, to: TO, via: lab) }
        assert_empty lab.calls
      end

      test "each specimen knows its position in the list answered" do
        older = specimen(collected_at: Time.new(2026, 10, 1, 8, 0), released_at: Time.new(2026, 10, 1, 14, 0), tests: [ potassium ])
        newer = specimen(collected_at: Time.new(2026, 11, 2, 8, 0), released_at: Time.new(2026, 11, 2, 15, 0), tests: [ glucose ])

        assert_equal [ 0, 1 ], read([ older, newer ]).map(&:position)
      end

      # --- the read is audited (#1337 review) ---
      #
      # With no via:, the read goes out to RPMS (ORWLRR INTERIMG, one call
      # per specimen) and must pass through AuditedBroker: it leaves a
      # RemoteProcedure row, and a read that cannot be written down does not
      # return. The FakeBroker answers "" (no specimen), so RpmsRpc::Lab.results
      # stops after the first call and answers [].

      class AuditedReadTest < ActiveSupport::TestCase
        include BrokerStubbing

        FROM = LabGatewayTest::FROM
        TO = LabGatewayTest::TO

        setup do
          AuditEvent.delete_all
          AuditContext.reset
        end

        teardown { AuditContext.reset }

        def interimg_events
          AuditEvent.where(entity_type: "RemoteProcedure", entity_identifier: "ORWLRR INTERIMG")
        end

        # Minitest 6 has no minitest/mock, so the audit store fails by swapping
        # AuditEvent.create_detached! and putting the original back in ensure.
        # Removing the stub alone would delete the real `def self.create_detached!`
        # for the rest of the process, and later audited tests would error.
        def with_broken_audit
          singleton = AuditEvent.singleton_class
          original = singleton.instance_method(:create_detached!)
          AuditEvent.define_singleton_method(:create_detached!) do |*, **|
            raise ActiveRecord::StatementInvalid, "audit store unavailable"
          end
          yield
        ensure
          if original
            singleton.send(:remove_method, :create_detached!)
            singleton.send(:define_method, :create_detached!, original)
          end
        end

        test "the real read leaves a RemoteProcedure audit row for ORWLRR INTERIMG" do
          fake = FakeBroker.new.on("ORWLRR INTERIMG", "")

          answer = use_broker(fake) { LabGateway.released_results(3, from: FROM, to: TO) }

          assert_equal [], answer
          assert_not_empty fake.calls_for("ORWLRR INTERIMG"), "the fake broker was not asked"
          event = interimg_events.order(:id).last
          refute_nil event, "ORWLRR INTERIMG was executed against RPMS without an audit row"
          assert_equal "0", event.outcome
          assert_equal "E", event.action
        end

        test "a read whose audit cannot be written does not return a result" do
          fake = FakeBroker.new.on("ORWLRR INTERIMG", "")

          with_broken_audit do
            use_broker(fake) do
              assert_raises(AuditedBroker::UnrecordedAccessError) do
                LabGateway.released_results(3, from: FROM, to: TO)
              end
            end
          end
        end

        test "the read through a fiber-scoped client (a user's session) is audited too" do
          configured = FakeBroker.new.on("ORWLRR INTERIMG", "")
          scoped = FakeBroker.new.on("ORWLRR INTERIMG", "")

          use_broker(configured) do
            RpmsRpc.with_client(scoped) { LabGateway.released_results(3, from: FROM, to: TO) }
          end

          assert_not_empty scoped.calls_for("ORWLRR INTERIMG"), "the scoped client was not used"
          assert_empty configured.calls, "the configured client was used instead of the scoped one"
          event = interimg_events.order(:id).last
          refute_nil event, "the read through the scoped client left no audit row"
          assert_equal "0", event.outcome
        end

        test "an injected via: is called and no broker is touched" do
          fake = FakeBroker.new.on("ORWLRR INTERIMG", "")
          lab = LabGatewayTest::FakeLab.new([])

          use_broker(fake) { LabGateway.released_results(3, from: FROM, to: TO, via: lab) }

          assert_equal [ { dfn: "3", from: FROM, to: TO } ], lab.calls
          assert_empty fake.calls
          assert_equal 0, interimg_events.count
        end
      end
    end
  end
end
