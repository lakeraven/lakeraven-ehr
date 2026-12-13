# frozen_string_literal: true

require "test_helper"
require "csv"

module Lakeraven
  module EHR
    module Reporting
      # Encounter and utilization summaries for a panel over a date range (#335).
      # Synthetic data only: DFNs 900001..900003, no real names or facilities.
      class EncounterReportTest < ActiveSupport::TestCase
        DFNS = [ 900001, 900002, 900003 ].freeze
        PERIOD = (Date.new(2026, 1, 1)..Date.new(2026, 6, 30)).freeze
        NOT_AVAILABLE = "not available"
        CSV_HEADER = %w[scope period_start period_end class_code encounters unique_patients].freeze

        # 3 patients across Q1 and Q2 with classes AMB and HH:
        #   Q1 AMB 3 encounters / 3 patients, Q2 AMB 1 / 1, Q2 HH 2 / 2.
        FIXTURE = {
          "900001" => [ [ "AMB", [ 2026, 2, 10 ] ], [ "AMB", [ 2026, 5, 3 ] ] ],
          "900002" => [ [ "AMB", [ 2026, 3, 1 ] ], [ "HH", [ 2026, 4, 15 ] ] ],
          "900003" => [ [ "AMB", [ 2026, 1, 20 ] ], [ "HH", [ 2026, 6, 30 ] ] ]
        }.freeze

        setup do
          @reader_calls = []
        end

        # -- construction --------------------------------------------------------

        test "builds with a panel, a Date range and a facility or system scope" do
          assert_nothing_raised { build_report(scope: :facility) }
          assert_nothing_raised { build_report(scope: :system) }
          assert_nothing_raised { build_report(period: Date.new(2026, 2, 10)..Date.new(2026, 2, 10)) }
        end

        test "scope must be exactly :facility or :system" do
          [ "facility", "system", nil, :region, :Facility, 1 ].each do |bad|
            assert_raises(ArgumentError, "scope #{bad.inspect} must be refused") { build_report(scope: bad) }
          end
        end

        test "period must be a Range of Date" do
          bad_periods = [
            nil,
            Date.new(2026, 1, 1),
            "2026-01-01..2026-06-30",
            ("2026-01-01".."2026-06-30"),
            (Time.utc(2026, 1, 1)..Time.utc(2026, 6, 30)),
            (Date.new(2026, 1, 1)..Time.utc(2026, 6, 30)),
            (1..180),
            [ Date.new(2026, 1, 1), Date.new(2026, 6, 30) ]
          ]
          bad_periods.each do |bad|
            assert_raises(ArgumentError, "period #{bad.inspect} must be refused") { build_report(period: bad) }
          end
        end

        test "period whose begin is after its end is refused" do
          assert_raises(ArgumentError) { build_report(period: Date.new(2026, 6, 30)..Date.new(2026, 1, 1)) }
        end

        test "a refused argument reads no encounters" do
          assert_raises(ArgumentError) { build_report(scope: :region) }
          assert_raises(ArgumentError) { build_report(period: nil) }
          assert_empty @reader_calls
        end

        # -- quarterly summary ---------------------------------------------------

        test "quarterly summary groups by calendar quarter and class with unique patients" do
          summary = build_report(scope: :facility).quarterly_summary

          assert_equal(
            {
              scope: "facility",
              period_start: Date.new(2026, 1, 1),
              period_end: Date.new(2026, 6, 30),
              rows: [
                { quarter: "2026-Q1", class_code: "AMB", encounters: 3, unique_patients: 3 },
                { quarter: "2026-Q2", class_code: "AMB", encounters: 1, unique_patients: 1 },
                { quarter: "2026-Q2", class_code: "HH", encounters: 2, unique_patients: 2 }
              ],
              demographic_bands: NOT_AVAILABLE,
              undated_encounters: 0
            },
            summary
          )
        end

        test "quarterly unique patients count a patient once per quarter and class" do
          encounters = { "900001" => [ enc("AMB", 2026, 2, 10), enc("AMB", 2026, 3, 12), enc("AMB", 2026, 5, 3) ] }
          rows = build_report(patient_dfns: [ 900001 ], encounters: encounters).quarterly_summary[:rows]

          assert_equal(
            [
              { quarter: "2026-Q1", class_code: "AMB", encounters: 2, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "AMB", encounters: 1, unique_patients: 1 }
            ],
            rows
          )
        end

        test "quarters are calendar quarters labelled YYYY-Qn and sorted by quarter then class" do
          encounters = {
            "900001" => [
              enc("HH", 2026, 11, 5), enc("AMB", 2026, 8, 1), enc("HH", 2026, 2, 28),
              enc("AMB", 2026, 2, 1), enc("AMB", 2025, 12, 31), enc("AMB", 2026, 4, 1)
            ]
          }
          report = build_report(
            patient_dfns: [ 900001 ], period: Date.new(2025, 10, 1)..Date.new(2026, 12, 31), encounters: encounters
          )

          assert_equal(
            [
              [ "2025-Q4", "AMB" ], [ "2026-Q1", "AMB" ], [ "2026-Q1", "HH" ],
              [ "2026-Q2", "AMB" ], [ "2026-Q3", "AMB" ], [ "2026-Q4", "HH" ]
            ],
            report.quarterly_summary[:rows].map { |row| [ row[:quarter], row[:class_code] ] }
          )
        end

        test "only quarter and class groups with an encounter appear" do
          rows = build_report.quarterly_summary[:rows]

          assert_nil rows.find { |row| row[:quarter] == "2026-Q1" && row[:class_code] == "HH" }
          assert rows.all? { |row| row[:encounters].positive? && row[:unique_patients].positive? }
        end

        # -- utilization summary -------------------------------------------------

        test "utilization summary shows total encounters and 3 unique patients" do
          summary = build_report(scope: :system).utilization_summary

          assert_equal(
            {
              scope: "system",
              period_start: Date.new(2026, 1, 1),
              period_end: Date.new(2026, 6, 30),
              total_encounters: 6,
              unique_patients: 3,
              by_class: {
                "AMB" => { encounters: 4, unique_patients: 3 },
                "HH" => { encounters: 2, unique_patients: 2 }
              },
              demographic_bands: NOT_AVAILABLE,
              undated_encounters: 0
            },
            summary
          )
        end

        test "visits outside the period are excluded by calendar date" do
          encounters = fixture_encounters
          encounters["900001"] += [ enc("AMB", 2025, 12, 31, 23, 59), enc("AMB", 2026, 7, 1, 0, 0) ]
          report = build_report(encounters: encounters)

          assert_equal 6, report.utilization_summary[:total_encounters]
          assert_equal 4, report.utilization_summary[:by_class]["AMB"][:encounters]
          assert_equal %w[2026-Q1 2026-Q2], report.quarterly_summary[:rows].map { |row| row[:quarter] }.uniq
        end

        test "visits on the first and last day of the period are included at any time of day" do
          encounters = { "900001" => [ enc("AMB", 2026, 1, 1, 0, 0), enc("HH", 2026, 6, 30, 23, 59) ] }
          summary = build_report(patient_dfns: [ 900001 ], encounters: encounters).utilization_summary

          assert_equal 2, summary[:total_encounters]
          assert_equal({ "AMB" => { encounters: 1, unique_patients: 1 }, "HH" => { encounters: 1, unique_patients: 1 } },
                       summary[:by_class])
        end

        test "a patient whose only visits are outside the period is not a unique patient" do
          encounters = fixture_encounters
          encounters["900003"] = [ enc("AMB", 2025, 12, 31), enc("HH", 2026, 7, 1) ]
          summary = build_report(encounters: encounters).utilization_summary

          assert_equal 4, summary[:total_encounters]
          assert_equal 2, summary[:unique_patients]
        end

        test "period_start may be a Date, a Time or a DateTime" do
          stub = Struct.new(:class_code, :period_start)
          encounters = {
            "900001" => [
              stub.new("AMB", Date.new(2026, 2, 10)),
              stub.new("AMB", Time.utc(2026, 2, 11, 9, 30)),
              stub.new("AMB", DateTime.new(2026, 5, 3, 14, 0, 0))
            ]
          }
          report = build_report(patient_dfns: [ 900001 ], encounters: encounters)

          assert_equal 3, report.utilization_summary[:total_encounters]
          assert_equal(
            [ [ "2026-Q1", 2 ], [ "2026-Q2", 1 ] ],
            report.quarterly_summary[:rows].map { |row| [ row[:quarter], row[:encounters] ] }
          )
        end

        # -- undated visits ------------------------------------------------------

        test "an undated visit is left out of every count and reported as undated" do
          encounters = fixture_encounters
          encounters["900002"] += [ Encounter.new(class_code: "AMB", period_start: nil, status: "finished") ]
          report = build_report(encounters: encounters)

          utilization = report.utilization_summary
          assert_equal 1, utilization[:undated_encounters]
          assert_equal 6, utilization[:total_encounters]
          assert_equal 3, utilization[:unique_patients]
          assert_equal({ encounters: 4, unique_patients: 3 }, utilization[:by_class]["AMB"])

          quarterly = report.quarterly_summary
          assert_equal 1, quarterly[:undated_encounters]
          assert_equal 6, quarterly[:rows].sum { |row| row[:encounters] }
        end

        test "a patient with only undated visits is not a unique patient" do
          encounters = { "900001" => [ Encounter.new(class_code: "HH", period_start: nil, status: "finished") ] }
          report = build_report(patient_dfns: [ 900001 ], encounters: encounters)
          summary = report.utilization_summary

          assert_equal 1, summary[:undated_encounters]
          assert_equal 0, summary[:total_encounters]
          assert_equal 0, summary[:unique_patients]
          assert_equal({}, summary[:by_class])
          assert_equal [], report.quarterly_summary[:rows]
          assert_kind_of Integer, summary[:undated_encounters]
        end

        # -- missing breakdowns are named, not zeroed ----------------------------

        test "an empty panel gives real zeros but demographic bands stay not available" do
          report = build_report(patient_dfns: [])

          utilization = report.utilization_summary
          assert_equal 0, utilization[:total_encounters]
          assert_equal 0, utilization[:unique_patients]
          assert_equal({}, utilization[:by_class])
          assert_equal 0, utilization[:undated_encounters]
          assert_equal NOT_AVAILABLE, utilization[:demographic_bands]

          quarterly = report.quarterly_summary
          assert_equal [], quarterly[:rows]
          assert_equal NOT_AVAILABLE, quarterly[:demographic_bands]

          assert_empty @reader_calls
        end

        test "demographic bands are the String not available, never 0 or nil" do
          report = build_report

          [ report.quarterly_summary[:demographic_bands], report.utilization_summary[:demographic_bands] ].each do |bands|
            assert_instance_of String, bands
            assert_equal NOT_AVAILABLE, bands
          end
        end

        # -- program metrics -----------------------------------------------------

        test "program metrics are the active panel, volume per class and the named missing breakdown" do
          metrics = build_report(scope: :facility).program_metrics

          assert_kind_of Array, metrics
          assert_equal 4, metrics.size
          assert_includes metrics, {
            name: "active_panel",
            label: "Active panel (patients with at least one encounter in the period)",
            value: 3,
            scope: "facility"
          }
          assert_includes metrics, {
            name: "encounter_volume", class_code: "AMB", label: "Encounter volume: AMB", value: 4, scope: "facility"
          }
          assert_includes metrics, {
            name: "encounter_volume", class_code: "HH", label: "Encounter volume: HH", value: 2, scope: "facility"
          }
          assert_includes metrics, {
            name: "demographic_bands", label: "Demographic bands", value: NOT_AVAILABLE, scope: "facility"
          }
        end

        test "every metric carries the report scope as a String" do
          { facility: "facility", system: "system" }.each do |scope, label|
            metrics = build_report(scope: scope).program_metrics

            assert_not_empty metrics
            metrics.each do |metric|
              assert_equal label, metric[:scope], "#{metric[:name]} must carry scope #{label}"
              assert metric.key?(:name) && metric.key?(:label) && metric.key?(:value)
            end
          end
        end

        test "an empty panel still reports an active panel of zero and names the missing breakdown" do
          metrics = build_report(patient_dfns: [], scope: :system).program_metrics

          assert_equal(
            [
              {
                name: "active_panel",
                label: "Active panel (patients with at least one encounter in the period)",
                value: 0,
                scope: "system"
              },
              { name: "demographic_bands", label: "Demographic bands", value: NOT_AVAILABLE, scope: "system" }
            ],
            metrics.sort_by { |metric| metric[:name] }
          )
        end

        # -- CSV export ----------------------------------------------------------

        test "CSV has the fixed header, a row per class, TOTAL and the named missing breakdown" do
          csv = build_report(scope: :facility).to_csv

          assert_kind_of String, csv
          assert_equal "scope,period_start,period_end,class_code,encounters,unique_patients", csv.lines.first.chomp
          assert_equal(
            [
              CSV_HEADER,
              %w[facility 2026-01-01 2026-06-30 AMB 4 3],
              %w[facility 2026-01-01 2026-06-30 HH 2 2],
              %w[facility 2026-01-01 2026-06-30 TOTAL 6 3],
              [ "facility", "2026-01-01", "2026-06-30", "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ]
            ],
            CSV.parse(csv)
          )
        end

        test "CSV totals match the utilization summary" do
          report = build_report(scope: :system)
          summary = report.utilization_summary
          table = CSV.parse(report.to_csv, headers: true)

          total = table.find { |row| row["class_code"] == "TOTAL" }
          assert_not_nil total
          assert_equal summary[:total_encounters], Integer(total["encounters"])
          assert_equal summary[:unique_patients], Integer(total["unique_patients"])
          assert_equal "system", total["scope"]

          summary[:by_class].each do |class_code, counts|
            row = table.find { |candidate| candidate["class_code"] == class_code }
            assert_not_nil row, "CSV must carry a row for #{class_code}"
            assert_equal counts[:encounters], Integer(row["encounters"])
            assert_equal counts[:unique_patients], Integer(row["unique_patients"])
          end
        end

        test "CSV class rows are sorted by class code" do
          encounters = { "900001" => [ enc("VR", 2026, 2, 1), enc("HH", 2026, 2, 2), enc("AMB", 2026, 2, 3) ] }
          table = CSV.parse(build_report(patient_dfns: [ 900001 ], encounters: encounters).to_csv, headers: true)

          assert_equal %w[AMB HH VR TOTAL demographic_bands], table.map { |row| row["class_code"] }
        end

        test "CSV for an empty panel has a zero TOTAL and still names the missing breakdown" do
          csv = build_report(patient_dfns: [], scope: :system).to_csv

          assert_equal(
            [
              CSV_HEADER,
              %w[system 2026-01-01 2026-06-30 TOTAL 0 0],
              [ "system", "2026-01-01", "2026-06-30", "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ]
            ],
            CSV.parse(csv)
          )
        end

        # -- one read per patient ------------------------------------------------

        test "each distinct DFN is read once per report, across every summary" do
          report = build_report

          report.quarterly_summary
          report.utilization_summary
          report.program_metrics
          report.to_csv
          report.utilization_summary

          assert_equal %w[900001 900002 900003], @reader_calls.map(&:to_s).sort
        end

        test "an Integer DFN and its String are the same patient" do
          report = build_report(patient_dfns: [ 900001, "900001", 900002, "900002", 900001 ])

          summary = report.utilization_summary
          report.quarterly_summary

          assert_equal %w[900001 900002], @reader_calls.map(&:to_s).sort
          assert_equal 4, summary[:total_encounters]
          assert_equal 2, summary[:unique_patients]
        end

        test "an injected reader is the only source: the gateway is not asked" do
          RpmsStandIn.answer(EncounterGateway, :visits) { |_dfn| [] }

          build_report.utilization_summary

          assert_empty RpmsStandIn.calls(EncounterGateway, :visits)
        end

        # -- default reader: the engine's encounter gateway -----------------------

        test "the default reader reads visits through the encounter gateway" do
          answer_visits(
            "900001" => [ visit_row(1, "A", 2026, 2, 10), visit_row(2, "A", 2026, 5, 3) ],
            "900002" => [ visit_row(3, "A", 2026, 3, 1), visit_row(4, "H", 2026, 4, 15) ],
            "900003" => [ visit_row(5, "T", 2026, 1, 20) ]
          )
          report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :facility)

          summary = report.utilization_summary
          assert_equal 5, summary[:total_encounters]
          assert_equal 3, summary[:unique_patients]
          assert_equal(
            {
              "AMB" => { encounters: 3, unique_patients: 2 },
              "IMP" => { encounters: 1, unique_patients: 1 },
              "VR" => { encounters: 1, unique_patients: 1 }
            },
            summary[:by_class]
          )
          assert_equal(
            [
              { quarter: "2026-Q1", class_code: "AMB", encounters: 2, unique_patients: 2 },
              { quarter: "2026-Q1", class_code: "VR", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "AMB", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "IMP", encounters: 1, unique_patients: 1 }
            ],
            report.quarterly_summary[:rows]
          )
        end

        test "the default reader asks the gateway once per distinct DFN" do
          answer_visits("900001" => [ visit_row(1, "A", 2026, 2, 10) ], "900002" => [])
          report = Reporting::EncounterReport.new(patient_dfns: [ 900001, "900001", 900002 ], period: PERIOD, scope: :system)

          report.quarterly_summary
          report.utilization_summary
          report.program_metrics
          report.to_csv

          calls = RpmsStandIn.calls(EncounterGateway, :visits)
          assert_equal %w[900001 900002], calls.map { |call| call[:args].first.to_s }.sort
        end

        test "a visit whose service category has no class is counted as unclassified, never as AMB" do
          answer_visits(
            "900001" => [ visit_row(1, "A", 2026, 2, 10), visit_row(2, "E", 2026, 2, 11) ],
            "900002" => [ visit_row(3, "E", 2026, 4, 15), visit_row(4, nil, 2026, 4, 16) ]
          )
          report = Reporting::EncounterReport.new(patient_dfns: [ 900001, 900002 ], period: PERIOD, scope: :facility)

          summary = report.utilization_summary
          assert_equal 4, summary[:total_encounters]
          assert_equal(
            {
              "AMB" => { encounters: 1, unique_patients: 1 },
              "unclassified" => { encounters: 3, unique_patients: 2 }
            },
            summary[:by_class]
          )
          assert_equal(
            [
              { quarter: "2026-Q1", class_code: "AMB", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q1", class_code: "unclassified", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "unclassified", encounters: 2, unique_patients: 1 }
            ],
            report.quarterly_summary[:rows]
          )
          assert_includes report.program_metrics, {
            name: "encounter_volume", class_code: "unclassified", label: "Encounter volume: unclassified",
            value: 3, scope: "facility"
          }
          assert_includes CSV.parse(report.to_csv), %w[facility 2026-01-01 2026-06-30 unclassified 3 2]
        end

        test "the default reader excludes out-of-period visits and reports undated ones" do
          answer_visits(
            "900001" => [
              visit_row(1, "A", 2025, 12, 31), visit_row(2, "A", 2026, 2, 10),
              visit_row(3, "A", 2026, 7, 1), visit_row(4, "A", nil)
            ]
          )
          summary = Reporting::EncounterReport.new(patient_dfns: [ 900001 ], period: PERIOD, scope: :facility).utilization_summary

          assert_equal 1, summary[:total_encounters]
          assert_equal 1, summary[:unique_patients]
          assert_equal 1, summary[:undated_encounters]
        end

        # -- failure: no partial totals ------------------------------------------

        test "a gateway raise propagates unchanged from every summary method" do
          boom = Class.new(StandardError)
          RpmsStandIn.answer(EncounterGateway, :visits) do |dfn|
            raise boom, "broker timeout" if dfn.to_s == "900002"

            [ visit_row(1, "A", 2026, 2, 10) ]
          end

          summary_methods.each do |summary|
            error = assert_raises(boom, "#{summary} must not return partial totals") do
              Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :facility).public_send(summary)
            end
            assert_equal "broker timeout", error.message
            assert_no_dfn error.message
          end
        end

        test "an injected reader's raise propagates unchanged from every summary method" do
          boom = Class.new(StandardError)
          failure = boom.new("source down")
          reader = FakeGateway.new(:call, ->(dfn) { dfn.to_s == "900003" ? raise(failure) : [ enc("AMB", 2026, 2, 10) ] })

          summary_methods.each do |summary|
            error = assert_raises(boom) do
              Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: reader)
                             .public_send(summary)
            end
            assert_same failure, error
            assert_no_dfn error.message
          end
        end

        test "a failed read keeps failing on the same report: no summary answers with partial totals" do
          boom = Class.new(StandardError)
          reader = ->(dfn) { dfn.to_s == "900002" ? raise(boom, "source down") : [ enc("AMB", 2026, 2, 10) ] }

          begin
            report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :facility, encounters_for: reader)
            summary_methods.each { |summary| assert_raises(boom) { report.public_send(summary) } }
          rescue boom
            # A report that reads at construction has already failed closed.
            pass
          end
        end

        test "a gateway answer that is not a list raises SourceUnavailable" do
          [ nil, {}, { visit_ien: 1 }, "ERROR", "" ].each do |not_a_list|
            RpmsStandIn.answer(EncounterGateway, :visits, with: not_a_list)

            summary_methods.each do |summary|
              error = assert_raises(Reporting::EncounterReport::SourceUnavailable, "#{not_a_list.inspect} via #{summary}") do
                Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :facility).public_send(summary)
              end
              assert_no_dfn error.message
            end
          end
        end

        test "an injected reader answer that is not a list raises SourceUnavailable" do
          [ nil, {}, "ERROR" ].each do |not_a_list|
            reader = ->(dfn) { dfn.to_s == "900003" ? not_a_list : [ enc("AMB", 2026, 2, 10) ] }

            summary_methods.each do |summary|
              error = assert_raises(Reporting::EncounterReport::SourceUnavailable) do
                Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: reader)
                               .public_send(summary)
              end
              assert_no_dfn error.message
            end
          end
        end

        test "SourceUnavailable is a StandardError" do
          assert_operator Reporting::EncounterReport::SourceUnavailable, :<, StandardError
          assert_not_operator Reporting::EncounterReport::SourceUnavailable, :<=, ArgumentError
        end

        # -- patient identifiers never appear in output --------------------------

        test "no summary, metric or CSV carries a patient identifier" do
          encounters = fixture_encounters
          encounters["900001"] += [ Encounter.new(class_code: "AMB", period_start: nil, status: "finished") ]
          report = build_report(encounters: encounters)

          outputs = {
            quarterly_summary: report.quarterly_summary.inspect,
            utilization_summary: report.utilization_summary.inspect,
            program_metrics: report.program_metrics.inspect,
            to_csv: report.to_csv
          }
          outputs.each { |name, text| assert_no_dfn text, "#{name} must not carry a patient identifier" }
        end

        test "default-reader output carries no patient identifier" do
          answer_visits(
            "900001" => [ visit_row(1, "A", 2026, 2, 10) ],
            "900002" => [ visit_row(2, "E", 2026, 4, 15) ],
            "900003" => [ visit_row(3, "A", nil) ]
          )
          report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :facility)

          [ report.quarterly_summary.inspect, report.utilization_summary.inspect,
            report.program_metrics.inspect, report.to_csv ].each { |text| assert_no_dfn text }
        end

        private

        def summary_methods = %i[quarterly_summary utilization_summary program_metrics to_csv]

        def enc(class_code, *time_parts)
          Encounter.new(class_code: class_code, period_start: Time.utc(*time_parts, *([ 12 ] if time_parts.size == 3)),
                        status: "finished")
        end

        def fixture_encounters
          FIXTURE.transform_values { |visits| visits.map { |class_code, date| enc(class_code, *date) } }
        end

        # A report over injected encounters, keyed by DFN string. Every reader
        # call is recorded in @reader_calls.
        def build_report(patient_dfns: DFNS, period: PERIOD, scope: :facility, encounters: fixture_encounters)
          calls = @reader_calls
          reader = lambda do |dfn|
            calls << dfn
            encounters.fetch(dfn.to_s, [])
          end
          Reporting::EncounterReport.new(patient_dfns: patient_dfns, period: period, scope: scope, encounters_for: reader)
        end

        # A row shaped like BEHOENCX VISITLST, as RpmsRpc::Encounter.visits returns it.
        def visit_row(visit_ien, service_category, *date)
          {
            visit_ien: visit_ien,
            service_category: service_category,
            datetime: (Time.utc(*date, 12) if date.first),
            category: "AMBULATORY",
            location_ien: 4001,
            provider_ien: 7001
          }
        end

        def answer_visits(rows_by_dfn)
          RpmsStandIn.answer(EncounterGateway, :visits) { |dfn| rows_by_dfn.fetch(dfn.to_s, []) }
        end

        def assert_no_dfn(text, message = nil)
          DFNS.each { |dfn| assert_not_includes text, dfn.to_s, message }
        end
      end
    end
  end
end
