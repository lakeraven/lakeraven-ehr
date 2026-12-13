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

        test "builds with a panel, a Date range, a reader and a facility or system scope" do
          assert_nothing_raised { build_report(scope: :facility) }
          assert_nothing_raised { build_report(scope: :system) }
          assert_nothing_raised { build_report(period: Date.new(2026, 2, 10)..Date.new(2026, 2, 10)) }
          assert_nothing_raised { build_report(patient_dfns: [ 900001, "900002" ]) }
        end

        test "scope must be exactly :facility or :system" do
          [ "facility", "system", nil, :region, :Facility, 1 ].each do |bad|
            assert_raises(ArgumentError, "scope #{bad.inspect} must be refused") { build_report(scope: bad) }
            assert_raises(ArgumentError, "scope #{bad.inspect} must be refused") do
              build_report(scope: bad, location_iens: [ LOCATION ])
            end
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
            (DateTime.new(2026, 1, 1)..DateTime.new(2026, 6, 30)),
            (Date.new(2026, 1, 1)..DateTime.new(2026, 6, 30)),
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

        test "an exclusive period is refused: the report labels its last day as included" do
          assert_raises(ArgumentError) { build_report(period: Date.new(2026, 1, 1)...Date.new(2026, 6, 30)) }
          assert_raises(ArgumentError) { build_report(period: Date.new(2026, 1, 1)...Date.new(2026, 7, 1), scope: :system) }
        end

        test "encounters_for is required: there is no default reader" do
          assert_raises(ArgumentError) do
            Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :facility, location_iens: [ LOCATION ])
          end
          assert_raises(ArgumentError) do
            Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system)
          end
        end

        test "encounters_for must be callable" do
          [ nil, [], {}, "reader", :visits, 1, EncounterGateway ].each do |bad|
            assert_raises(ArgumentError, "encounters_for #{bad.inspect} must be refused") do
              Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: bad)
            end
            assert_raises(ArgumentError, "encounters_for #{bad.inspect} must be refused") do
              Reporting::EncounterReport.new(
                patient_dfns: DFNS, period: PERIOD, scope: :facility, location_iens: [ LOCATION ], encounters_for: bad
              )
            end
          end
        end

        test "patient_dfns must be an Array" do
          [ nil, 900001, "900001", { 900001 => true }, "900001,900002" ].each do |bad|
            assert_raises(ArgumentError, "patient_dfns #{bad.class} must be refused") { build_report(patient_dfns: bad) }
          end
        end

        test "every DFN must be a positive Integer or a String of digits with no leading zero" do
          bad_dfns = [ nil, "", " 1", "1 ", "01", 1.0, 0, -1, [ 1, 2 ], "abc", "0", "-1", "1.0", "900001\n", :"900001", true ]
          bad_dfns.each do |bad|
            assert_raises(ArgumentError, "DFN #{bad.inspect} must be refused") { build_report(patient_dfns: [ bad ]) }
            assert_raises(ArgumentError, "DFN #{bad.inspect} must be refused after a good one") do
              build_report(patient_dfns: [ 900001, bad ], scope: :system)
            end
          end
          assert_empty @reader_calls
        end

        test "a refused DFN is never quoted in the error message" do
          [ " 900001", "0900001", 900001.0, "900001x", -900001, [ 900001 ] ].each do |bad|
            error = assert_raises(ArgumentError) { build_report(patient_dfns: [ 900002, bad ]) }

            assert_not_includes error.message, "900001"
            assert_not_includes error.message, "900002"
          end
        end

        test "facility scope requires location_iens" do
          assert_raises(ArgumentError) { build_report(scope: :facility, location_iens: OMIT) }
          assert_raises(ArgumentError) { build_report(scope: :facility, location_iens: nil) }
        end

        test "location_iens must be a non-empty Array of positive Integers or digit Strings" do
          bad_lists = [
            [], 4001, "4001", { 4001 => true },
            [ 0 ], [ -1 ], [ 4001.0 ], [ nil ], [ "" ], [ " 4001" ], [ "04001" ], [ "abc" ], [ [ 4001 ] ], [ 4001, 0 ], [ 4001, "x" ]
          ]
          bad_lists.each do |bad|
            assert_raises(ArgumentError, "location_iens #{bad.inspect} must be refused") do
              build_report(scope: :facility, location_iens: bad)
            end
          end
          assert_empty @reader_calls
        end

        test "system scope must not be given location_iens" do
          assert_raises(ArgumentError) { build_report(scope: :system, location_iens: [ LOCATION ]) }
          assert_raises(ArgumentError) { build_report(scope: :system, location_iens: [ LOCATION, OTHER_LOCATION ]) }
        end

        test "a refused argument reads no encounters" do
          assert_raises(ArgumentError) { build_report(scope: :region) }
          assert_raises(ArgumentError) { build_report(period: nil) }
          assert_raises(ArgumentError) { build_report(patient_dfns: [ 900001, "01" ]) }
          assert_raises(ArgumentError) { build_report(scope: :facility, location_iens: []) }
          assert_raises(ArgumentError) { build_report(scope: :system, location_iens: [ LOCATION ]) }
          assert_raises(ArgumentError) { build_report(period: Date.new(2026, 1, 1)...Date.new(2026, 6, 30)) }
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
              undated_encounters: 0,
              unclassified_encounters: 0,
              unlocated_encounters: 0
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
              undated_encounters: 0,
              unclassified_encounters: 0,
              unlocated_encounters: 0
            },
            summary
          )
        end

        test "facility utilization summary carries the same keys and the facility label" do
          summary = build_report(scope: :facility).utilization_summary

          assert_equal(
            {
              scope: "facility",
              period_start: Date.new(2026, 1, 1),
              period_end: Date.new(2026, 6, 30),
              total_encounters: 6,
              unique_patients: 3,
              by_class: {
                "AMB" => { encounters: 4, unique_patients: 3 },
                "HH" => { encounters: 2, unique_patients: 2 }
              },
              demographic_bands: NOT_AVAILABLE,
              undated_encounters: 0,
              unclassified_encounters: 0,
              unlocated_encounters: 0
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

        test "period_start may be a Date, a Time, a DateTime or an ActiveSupport::TimeWithZone" do
          # 03:00 UTC on 1 April is 31 March on the Anchorage wall clock: Q1.
          zoned = Time.utc(2026, 4, 1, 3, 0).in_time_zone("America/Anchorage")
          assert_instance_of ActiveSupport::TimeWithZone, zoned
          encounters = {
            "900001" => [
              row("AMB", Date.new(2026, 2, 10)),
              row("AMB", Time.utc(2026, 2, 11, 9, 30)),
              row("AMB", DateTime.new(2026, 5, 3, 14, 0, 0)),
              row("AMB", zoned)
            ]
          }

          [ :facility, :system ].each do |scope|
            report = build_report(patient_dfns: [ 900001 ], scope: scope, encounters: encounters)

            assert_equal 4, report.utilization_summary[:total_encounters]
            assert_equal(
              [ [ "2026-Q1", 3 ], [ "2026-Q2", 1 ] ],
              report.quarterly_summary[:rows].map { |row| [ row[:quarter], row[:encounters] ] }
            )
            assert_equal 0, report.utilization_summary[:undated_encounters]
          end
        end

        test "a period_start that is not nil, a Date or a time fails the report: Strings and numbers are never parsed" do
          bad_dates = [
            "3260210", "04/03/2026", "2026-02-10", "2026-02-10T12:00:00Z", "", "not a date",
            3260210, 20260210, 0, 3260210.12, 1.0, :today, [ 2026, 2, 10 ], true
          ]

          bad_dates.each { |bad| assert_unreadable("period_start #{bad.inspect}") { row("AMB", bad) } }
        end

        test "the reader supplies RPMS wall-clock times: a visit is placed by the date its value shows, not its UTC date" do
          # 23:30 on the last day and 00:30 on the first day, as written on the
          # RPMS wall clock. In UTC the first is 1 July and the second is 31 December.
          late = Time.new(2026, 6, 30, 23, 30, 0, "-08:00")
          early = Time.new(2026, 1, 1, 0, 30, 0, "+09:00")
          # Wall-clock 1 July and 31 December; in UTC they are 30 June and 1 January.
          after = Time.new(2026, 7, 1, 0, 30, 0, "+09:00")
          before = Time.new(2025, 12, 31, 23, 30, 0, "-08:00")
          encounters = { "900001" => [ row("AMB", late), row("HH", early), row("AMB", after), row("AMB", before) ] }
          report = build_report(patient_dfns: [ 900001 ], encounters: encounters)

          assert_equal 2, report.utilization_summary[:total_encounters]
          assert_equal(
            [
              { quarter: "2026-Q1", class_code: "HH", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "AMB", encounters: 1, unique_patients: 1 }
            ],
            report.quarterly_summary[:rows]
          )
        end

        # -- only finished encounters are utilization ----------------------------

        test "only finished encounters are counted; any other valid status is left out of every count" do
          not_finished = Encounter::VALID_STATUSES - [ "finished" ]
          assert_equal %w[arrived cancelled entered-in-error in-progress onleave planned triaged unknown], not_finished.sort
          encounters = fixture_encounters
          encounters["900001"] += not_finished.map { |status| row("AMB", Time.utc(2026, 2, 12, 12), status) }
          # Not finished and undated, unclassified or with no location: none is reported apart.
          encounters["900002"] += [
            row("AMB", nil, "cancelled"),
            row(nil, Time.utc(2026, 2, 12, 12), "planned"),
            row("AMB", Time.utc(2026, 2, 12, 12), "arrived", nil),
            row(nil, nil, "entered-in-error", nil)
          ]

          [ :facility, :system ].each do |scope|
            report = build_report(scope: scope, encounters: encounters)

            assert_fixture_counts report
            [ report.utilization_summary, report.quarterly_summary ].each do |summary|
              assert_equal 0, summary[:undated_encounters]
              assert_equal 0, summary[:unclassified_encounters]
              assert_equal 0, summary[:unlocated_encounters]
            end
          end
        end

        test "a status that is not exactly a valid encounter status fails the report: it is never read as not finished" do
          bad_statuses = [ nil, "", :finished, "FINISHED", "Finished", "Finished ", "finished ", " finished", "done", 1, true ]

          bad_statuses.each { |bad| assert_unreadable("status #{bad.inspect}") { row("AMB", Time.utc(2026, 2, 12, 12), bad) } }
        end

        test "a panel whose only encounters have no status fails: it is not an all-zero report" do
          encounters = DFNS.to_h { |dfn| [ dfn.to_s, [ row("AMB", Time.utc(2026, 2, 12, 12), nil) ] ] }

          { facility: [ LOCATION ], system: OMIT }.each do |scope, location_iens|
            summary_methods.each do |summary|
              report = build_report(scope: scope, location_iens: location_iens, encounters: encounters)
              assert_raises(Reporting::EncounterReport::SourceUnavailable, "#{scope} #{summary}") { report.public_send(summary) }
            end
          end
        end

        test "a patient with no finished encounter is not a unique patient or in the active panel" do
          encounters = fixture_encounters
          encounters["900003"] = [ enc("AMB", 2026, 1, 20, status: "cancelled"), enc("HH", 2026, 6, 30, status: "planned") ]
          report = build_report(encounters: encounters, scope: :system)

          assert_equal 4, report.utilization_summary[:total_encounters]
          assert_equal 2, report.utilization_summary[:unique_patients]
          assert_equal 2, metric(report, "active_panel")[:value]
          assert_equal %w[system 2026-01-01 2026-06-30 TOTAL 4 2], csv_row(report, "TOTAL")
        end

        # -- facility scope counts only the named locations ----------------------

        test "a facility report excludes a visit at another location; a system report counts it" do
          encounters = fixture_encounters
          encounters["900001"] += [ enc("AMB", 2026, 2, 20, location_ien: OTHER_LOCATION) ]
          encounters["900002"] += [ enc("VR", 2026, 5, 20, location_ien: OTHER_LOCATION) ]

          facility = build_report(scope: :facility, location_iens: [ LOCATION ], encounters: encounters)
          assert_fixture_counts facility
          assert_equal "facility", facility.utilization_summary[:scope]

          system = build_report(scope: :system, encounters: encounters)
          summary = system.utilization_summary
          assert_equal 8, summary[:total_encounters]
          assert_equal 3, summary[:unique_patients]
          assert_equal(
            {
              "AMB" => { encounters: 5, unique_patients: 3 },
              "HH" => { encounters: 2, unique_patients: 2 },
              "VR" => { encounters: 1, unique_patients: 1 }
            },
            summary[:by_class]
          )
          assert_equal "system", summary[:scope]
        end

        test "a facility report counts every listed location and nothing else" do
          encounters = {
            "900001" => [
              enc("AMB", 2026, 2, 10, location_ien: LOCATION),
              enc("AMB", 2026, 2, 11, location_ien: OTHER_LOCATION),
              enc("AMB", 2026, 2, 12, location_ien: 4003)
            ],
            "900002" => [ enc("HH", 2026, 4, 15, location_ien: 4003) ]
          }
          report = build_report(
            patient_dfns: [ 900001, 900002 ], location_iens: [ LOCATION, OTHER_LOCATION ], encounters: encounters
          )
          summary = report.utilization_summary

          assert_equal 2, summary[:total_encounters]
          assert_equal 1, summary[:unique_patients]
          assert_equal({ "AMB" => { encounters: 2, unique_patients: 1 } }, summary[:by_class])
          assert_equal 1, metric(report, "active_panel")[:value]
        end

        test "a patient seen only at another location is not a facility unique patient" do
          encounters = fixture_encounters
          encounters["900003"] = encounters["900003"].map { |encounter| relocate(encounter, OTHER_LOCATION) }
          report = build_report(encounters: encounters)

          assert_equal 4, report.utilization_summary[:total_encounters]
          assert_equal 2, report.utilization_summary[:unique_patients]
          assert_equal(
            [
              { quarter: "2026-Q1", class_code: "AMB", encounters: 2, unique_patients: 2 },
              { quarter: "2026-Q2", class_code: "AMB", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "HH", encounters: 1, unique_patients: 1 }
            ],
            report.quarterly_summary[:rows]
          )
        end

        test "undated and unclassified visits at another location are not reported by a facility report" do
          encounters = fixture_encounters
          encounters["900001"] += [
            row("AMB", nil, "finished", OTHER_LOCATION),
            row(nil, Time.utc(2026, 2, 12, 12), "finished", OTHER_LOCATION)
          ]

          facility = build_report(encounters: encounters).utilization_summary
          assert_equal 0, facility[:undated_encounters]
          assert_equal 0, facility[:unclassified_encounters]
          assert_equal 0, facility[:unlocated_encounters]

          system = build_report(scope: :system, encounters: encounters).utilization_summary
          assert_equal 1, system[:undated_encounters]
          assert_equal 1, system[:unclassified_encounters]
          assert_equal 6, system[:total_encounters]
        end

        test "location IENs given as digit Strings name the same locations as Integers" do
          encounters = fixture_encounters
          encounters["900001"] += [ enc("AMB", 2026, 2, 20, location_ien: OTHER_LOCATION) ]

          assert_fixture_counts build_report(location_iens: [ LOCATION.to_s ], encounters: encounters)
          assert_equal 7, build_report(location_iens: [ LOCATION.to_s, OTHER_LOCATION ], encounters: encounters)
                            .utilization_summary[:total_encounters]
        end

        test "a visit's location_ien is compared as an Integer; a facility report counts a visit with no location as unlocated" do
          encounters = {
            "900001" => [
              row("AMB", Time.utc(2026, 2, 10, 12), "finished", LOCATION.to_s),
              row("AMB", Time.utc(2026, 2, 11, 12), "finished", nil),
              row("AMB", Time.utc(2026, 2, 12, 12), "finished", OTHER_LOCATION.to_s)
            ]
          }

          facility = build_report(patient_dfns: [ 900001 ], encounters: encounters)
          assert_equal 1, facility.utilization_summary[:total_encounters]
          assert_equal 1, facility.utilization_summary[:unlocated_encounters]

          system = build_report(patient_dfns: [ 900001 ], scope: :system, encounters: encounters)
          assert_equal 3, system.utilization_summary[:total_encounters]
          assert_equal 0, system.utilization_summary[:unlocated_encounters]
        end

        test "a location_ien that is not nil, a positive Integer or a String of digits fails the report" do
          bad_locations = [
            "4001abc", 4001.9, 4001.0, 0, -1, "", " 4001", "4001 ", "04001", "0", "-1", "4001.0", "4001\n",
            :"4001", [ 4001 ], true
          ]

          bad_locations.each do |bad|
            assert_unreadable("location_ien #{bad.inspect}") { row("AMB", Time.utc(2026, 2, 12, 12), "finished", bad) }
          end
        end

        # -- finished visits with no location ------------------------------------

        test "a facility report counts a finished visit with no location as unlocated and nowhere else" do
          encounters = fixture_encounters
          encounters["900001"] += [
            row("AMB", Time.utc(2026, 2, 12, 12), "finished", nil),
            row("HH", nil, "finished", nil),
            row(nil, Time.utc(2026, 2, 13, 12), "finished", nil),
            row(nil, nil, "finished", nil)
          ]
          report = build_report(encounters: encounters)

          assert_fixture_counts report
          [ report.utilization_summary, report.quarterly_summary ].each do |summary|
            assert_equal 4, summary[:unlocated_encounters]
            assert_kind_of Integer, summary[:unlocated_encounters]
            assert_equal 0, summary[:undated_encounters]
            assert_equal 0, summary[:unclassified_encounters]
          end
          assert_includes report.program_metrics, { name: "unlocated_encounters", label: UNLOCATED_LABEL, value: 4, scope: "facility" }
          assert_equal 0, metric(report, "undated_encounters")[:value]
          assert_equal 0, metric(report, "unclassified_encounters")[:value]
          assert_equal [ "facility", "2026-01-01", "2026-06-30", "unlocated_encounters", "4", NOT_AVAILABLE ],
                       CSV.parse(report.to_csv).last
          assert_equal "0", csv_row(report, "undated_encounters")[4]
          assert_equal "0", csv_row(report, "unclassified_encounters")[4]
        end

        test "a system report counts visits with no location normally and reports none as unlocated" do
          encounters = fixture_encounters
          encounters["900001"] += [
            row("AMB", Time.utc(2026, 2, 12, 12), "finished", nil),
            row("HH", nil, "finished", nil),
            row(nil, Time.utc(2026, 2, 13, 12), "finished", nil),
            row(nil, nil, "finished", nil)
          ]
          report = build_report(scope: :system, encounters: encounters)
          summary = report.utilization_summary

          assert_equal 7, summary[:total_encounters]
          assert_equal 3, summary[:unique_patients]
          assert_equal({ encounters: 5, unique_patients: 3 }, summary[:by_class]["AMB"])
          assert_equal 2, summary[:undated_encounters]
          assert_equal 1, summary[:unclassified_encounters]
          assert_equal 0, summary[:unlocated_encounters]
          assert_equal 0, report.quarterly_summary[:unlocated_encounters]
          assert_includes report.program_metrics, { name: "unlocated_encounters", label: UNLOCATED_LABEL, value: 0, scope: "system" }
          assert_equal [ "system", "2026-01-01", "2026-06-30", "unlocated_encounters", "0", NOT_AVAILABLE ],
                       CSV.parse(report.to_csv).last
        end

        test "an unlocated visit dated outside the period, or not finished, is not reported by a facility report" do
          encounters = fixture_encounters
          encounters["900001"] += [
            row("AMB", Time.utc(2025, 12, 31, 12), "finished", nil),
            row("AMB", Time.utc(2026, 7, 1, 12), "finished", nil),
            row("AMB", Time.utc(2026, 2, 12, 12), "cancelled", nil),
            row("AMB", nil, "planned", nil),
            row("AMB", Time.utc(2026, 6, 30, 23, 59), "finished", nil)
          ]
          report = build_report(encounters: encounters)

          assert_fixture_counts report
          assert_equal 1, report.utilization_summary[:unlocated_encounters]
          assert_equal 1, report.quarterly_summary[:unlocated_encounters]
          assert_equal 0, report.utilization_summary[:undated_encounters]
        end

        test "a patient whose only finished visits have no location is not a facility unique patient" do
          encounters = fixture_encounters
          encounters["900003"] = encounters["900003"].map { |encounter| relocate(encounter, nil) }
          report = build_report(encounters: encounters)

          assert_equal 4, report.utilization_summary[:total_encounters]
          assert_equal 2, report.utilization_summary[:unique_patients]
          assert_equal 2, report.utilization_summary[:unlocated_encounters]
          assert_equal 2, metric(report, "active_panel")[:value]
          assert_equal %w[facility 2026-01-01 2026-06-30 TOTAL 4 2], csv_row(report, "TOTAL")

          system = build_report(scope: :system, encounters: encounters)
          assert_fixture_counts system
          assert_equal 0, system.utilization_summary[:unlocated_encounters]
        end

        test "a located visit that is undated and unclassified is counted as undated only" do
          encounters = fixture_encounters
          encounters["900002"] += [ row(nil, nil), row("amb", nil) ]

          [ :facility, :system ].each do |scope|
            report = build_report(scope: scope, encounters: encounters)

            assert_fixture_counts report
            [ report.utilization_summary, report.quarterly_summary ].each do |summary|
              assert_equal 2, summary[:undated_encounters]
              assert_equal 0, summary[:unclassified_encounters]
              assert_equal 0, summary[:unlocated_encounters]
            end
            assert_equal 2, metric(report, "undated_encounters")[:value]
            assert_equal 0, metric(report, "unclassified_encounters")[:value]
            assert_equal "2", csv_row(report, "undated_encounters")[4]
            assert_equal "0", csv_row(report, "unclassified_encounters")[4]
          end
        end

        # -- encounters with no recognised class ---------------------------------

        test "an encounter whose class is not a recognised class code is counted apart, never as a class" do
          odd_classes = [ nil, "", "amb", "AMB ", " AMB", :AMB, "unclassified", "TOTAL", "demographic_bands", "XX", 7 ]
          encounters = fixture_encounters
          encounters["900001"] += odd_classes.map { |class_code| row(class_code, Time.utc(2026, 2, 12, 12)) }
          report = build_report(encounters: encounters)

          assert_fixture_counts report
          assert_equal odd_classes.size, report.utilization_summary[:unclassified_encounters]
          assert_equal odd_classes.size, report.quarterly_summary[:unclassified_encounters]
          assert_kind_of Integer, report.utilization_summary[:unclassified_encounters]
          assert_equal 0, report.utilization_summary[:undated_encounters]
          assert_equal %w[AMB HH], report.program_metrics.filter_map { |candidate| candidate[:class_code] }.sort
          assert_equal %w[AMB HH TOTAL demographic_bands undated_encounters unclassified_encounters unlocated_encounters],
                       CSV.parse(report.to_csv, headers: true).map { |line| line["class_code"] }
        end

        test "every recognised class code is counted as its own class" do
          codes = Encounter::VALID_CLASS_CODES
          encounters = { "900001" => codes.map { |class_code| row(class_code, Time.utc(2026, 2, 12, 12)) } }
          summary = build_report(patient_dfns: [ 900001 ], encounters: encounters).utilization_summary

          assert_equal codes.size, summary[:total_encounters]
          assert_equal codes.sort, summary[:by_class].keys
          assert_equal 0, summary[:unclassified_encounters]
        end

        test "nil and mixed class codes do not crash any summary" do
          encounters = {
            "900001" => [ row(nil, Time.utc(2026, 2, 10, 12)), row("HH", Time.utc(2026, 2, 11, 12)) ],
            "900002" => [ row(:AMB, Time.utc(2026, 4, 15, 12)), row(nil, Time.utc(2026, 4, 16, 12)), row(3, Time.utc(2026, 4, 17, 12)) ]
          }
          report = build_report(patient_dfns: [ 900001, 900002 ], encounters: encounters)

          summary_methods.each { |summary| assert_nothing_raised { report.public_send(summary) } }
          assert_equal({ "HH" => { encounters: 1, unique_patients: 1 } }, report.utilization_summary[:by_class])
          assert_equal [ { quarter: "2026-Q1", class_code: "HH", encounters: 1, unique_patients: 1 } ],
                       report.quarterly_summary[:rows]
          assert_equal 4, report.utilization_summary[:unclassified_encounters]
        end

        test "a patient with only unclassified encounters is not a unique patient or in the active panel" do
          encounters = { "900001" => [ row(nil, Time.utc(2026, 2, 10, 12)), row("amb", Time.utc(2026, 5, 3, 12)) ] }
          report = build_report(patient_dfns: [ 900001 ], encounters: encounters, scope: :system)
          summary = report.utilization_summary

          assert_equal 2, summary[:unclassified_encounters]
          assert_equal 0, summary[:total_encounters]
          assert_equal 0, summary[:unique_patients]
          assert_equal({}, summary[:by_class])
          assert_equal [], report.quarterly_summary[:rows]
          assert_equal 0, metric(report, "active_panel")[:value]
          assert_equal %w[system 2026-01-01 2026-06-30 TOTAL 0 0], csv_row(report, "TOTAL")
        end

        test "an unclassified encounter outside the period is not reported" do
          encounters = fixture_encounters
          encounters["900001"] += [
            row(nil, Time.utc(2025, 12, 31, 12)), row("amb", Time.utc(2026, 7, 1, 12)), row(nil, Time.utc(2026, 6, 30, 23, 59))
          ]
          report = build_report(encounters: encounters)

          assert_fixture_counts report
          assert_equal 1, report.utilization_summary[:unclassified_encounters]
          assert_equal 1, report.quarterly_summary[:unclassified_encounters]
        end

        # -- undated visits ------------------------------------------------------

        test "an undated visit is left out of every count and reported as undated" do
          encounters = fixture_encounters
          encounters["900002"] += [ undated("AMB") ]
          report = build_report(encounters: encounters)

          utilization = report.utilization_summary
          assert_equal 1, utilization[:undated_encounters]
          assert_equal 6, utilization[:total_encounters]
          assert_equal 3, utilization[:unique_patients]
          assert_equal({ encounters: 4, unique_patients: 3 }, utilization[:by_class]["AMB"])
          assert_equal 0, utilization[:unclassified_encounters]

          quarterly = report.quarterly_summary
          assert_equal 1, quarterly[:undated_encounters]
          assert_equal 6, quarterly[:rows].sum { |row| row[:encounters] }
        end

        test "a patient with only undated visits is not a unique patient" do
          encounters = { "900001" => [ undated("HH") ] }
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
          assert_equal 0, utilization[:unclassified_encounters]
          assert_equal 0, utilization[:unlocated_encounters]
          assert_equal NOT_AVAILABLE, utilization[:demographic_bands]

          quarterly = report.quarterly_summary
          assert_equal [], quarterly[:rows]
          assert_equal 0, quarterly[:undated_encounters]
          assert_equal 0, quarterly[:unclassified_encounters]
          assert_equal 0, quarterly[:unlocated_encounters]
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

        test "program metrics report a facility's unlocated encounters, matching the summary" do
          encounters = fixture_encounters
          encounters["900001"] += [ row("AMB", Time.utc(2026, 2, 12, 12), "finished", nil), undated("AMB") ]
          encounters["900003"] += [ row("HH", nil, "finished", nil), row("amb", Time.utc(2026, 4, 12, 12)) ]
          report = build_report(scope: :facility, encounters: encounters)
          metrics = report.program_metrics

          assert_equal 7, metrics.size
          assert_includes metrics, { name: "unlocated_encounters", label: UNLOCATED_LABEL, value: 2, scope: "facility" }
          assert_includes metrics, { name: "undated_encounters", label: UNDATED_LABEL, value: 1, scope: "facility" }
          assert_includes metrics, { name: "unclassified_encounters", label: UNCLASSIFIED_LABEL, value: 1, scope: "facility" }
          assert_equal 3, metric(report, "active_panel")[:value]
          assert_equal report.utilization_summary[:unlocated_encounters], metric(report, "unlocated_encounters")[:value]
          assert_equal report.quarterly_summary[:unlocated_encounters], Integer(csv_row(report, "unlocated_encounters")[4])
        end

        test "program metrics are the active panel, volume per class, the named missing breakdown and the uncounted" do
          metrics = build_report(scope: :facility).program_metrics

          assert_kind_of Array, metrics
          assert_equal 7, metrics.size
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
          assert_includes metrics, {
            name: "undated_encounters", label: UNDATED_LABEL, value: 0, scope: "facility"
          }
          assert_includes metrics, {
            name: "unclassified_encounters", label: UNCLASSIFIED_LABEL, value: 0, scope: "facility"
          }
          assert_includes metrics, {
            name: "unlocated_encounters", label: "Encounters with no location (not counted)", value: 0, scope: "facility"
          }
        end

        test "program metrics report how many encounters were undated or unclassified" do
          encounters = fixture_encounters
          encounters["900001"] += [ undated("AMB"), undated("HH") ]
          encounters["900002"] += [ row(nil, Time.utc(2026, 2, 12, 12)), row("amb", Time.utc(2026, 4, 12, 12)),
                                    row("TOTAL", Time.utc(2026, 4, 13, 12)) ]
          report = build_report(scope: :system, encounters: encounters)
          metrics = report.program_metrics

          assert_equal 7, metrics.size
          assert_includes metrics, { name: "unlocated_encounters", label: UNLOCATED_LABEL, value: 0, scope: "system" }
          assert_includes metrics, { name: "undated_encounters", label: UNDATED_LABEL, value: 2, scope: "system" }
          assert_includes metrics, { name: "unclassified_encounters", label: UNCLASSIFIED_LABEL, value: 3, scope: "system" }
          assert_equal 3, metric(report, "active_panel")[:value]
          assert_equal report.utilization_summary[:undated_encounters], metric(report, "undated_encounters")[:value]
          assert_equal report.utilization_summary[:unclassified_encounters], metric(report, "unclassified_encounters")[:value]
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
              { name: "demographic_bands", label: "Demographic bands", value: NOT_AVAILABLE, scope: "system" },
              { name: "unclassified_encounters", label: UNCLASSIFIED_LABEL, value: 0, scope: "system" },
              { name: "undated_encounters", label: UNDATED_LABEL, value: 0, scope: "system" },
              { name: "unlocated_encounters", label: UNLOCATED_LABEL, value: 0, scope: "system" }
            ],
            metrics.sort_by { |metric| metric[:name] }
          )
        end

        # -- CSV export ----------------------------------------------------------

        test "CSV has the fixed header, a row per class, TOTAL, the named missing breakdown and the uncounted rows" do
          csv = build_report(scope: :facility).to_csv

          assert_kind_of String, csv
          assert_equal "scope,period_start,period_end,class_code,encounters,unique_patients", csv.lines.first.chomp
          assert_equal(
            [
              CSV_HEADER,
              %w[facility 2026-01-01 2026-06-30 AMB 4 3],
              %w[facility 2026-01-01 2026-06-30 HH 2 2],
              %w[facility 2026-01-01 2026-06-30 TOTAL 6 3],
              [ "facility", "2026-01-01", "2026-06-30", "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ],
              [ "facility", "2026-01-01", "2026-06-30", "undated_encounters", "0", NOT_AVAILABLE ],
              [ "facility", "2026-01-01", "2026-06-30", "unclassified_encounters", "0", NOT_AVAILABLE ],
              [ "facility", "2026-01-01", "2026-06-30", "unlocated_encounters", "0", NOT_AVAILABLE ]
            ],
            CSV.parse(csv)
          )
        end

        test "CSV carries the undated and unclassified counts the summary shows" do
          encounters = fixture_encounters
          encounters["900001"] += [ undated("AMB") ]
          encounters["900003"] += [ row(nil, Time.utc(2026, 2, 12, 12)), row("AMB ", Time.utc(2026, 4, 12, 12)) ]
          report = build_report(scope: :system, encounters: encounters)

          assert_equal(
            [
              CSV_HEADER,
              %w[system 2026-01-01 2026-06-30 AMB 4 3],
              %w[system 2026-01-01 2026-06-30 HH 2 2],
              %w[system 2026-01-01 2026-06-30 TOTAL 6 3],
              [ "system", "2026-01-01", "2026-06-30", "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ],
              [ "system", "2026-01-01", "2026-06-30", "undated_encounters", "1", NOT_AVAILABLE ],
              [ "system", "2026-01-01", "2026-06-30", "unclassified_encounters", "2", NOT_AVAILABLE ],
              [ "system", "2026-01-01", "2026-06-30", "unlocated_encounters", "0", NOT_AVAILABLE ]
            ],
            CSV.parse(report.to_csv)
          )
          assert_equal report.utilization_summary[:undated_encounters], Integer(csv_row(report, "undated_encounters")[4])
          assert_equal report.utilization_summary[:unclassified_encounters],
                       Integer(csv_row(report, "unclassified_encounters")[4])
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

          assert_equal %w[AMB HH VR TOTAL demographic_bands undated_encounters unclassified_encounters unlocated_encounters],
                       table.map { |row| row["class_code"] }
        end

        test "CSV for an empty panel has a zero TOTAL and still names the missing breakdown" do
          csv = build_report(patient_dfns: [], scope: :system).to_csv

          assert_equal(
            [
              CSV_HEADER,
              %w[system 2026-01-01 2026-06-30 TOTAL 0 0],
              [ "system", "2026-01-01", "2026-06-30", "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ],
              [ "system", "2026-01-01", "2026-06-30", "undated_encounters", "0", NOT_AVAILABLE ],
              [ "system", "2026-01-01", "2026-06-30", "unclassified_encounters", "0", NOT_AVAILABLE ],
              [ "system", "2026-01-01", "2026-06-30", "unlocated_encounters", "0", NOT_AVAILABLE ]
            ],
            CSV.parse(csv)
          )
        end

        # -- one read per patient ------------------------------------------------

        test "each distinct DFN is read once per report, across every summary, as a String" do
          report = build_report

          report.quarterly_summary
          report.utilization_summary
          report.program_metrics
          report.to_csv
          report.utilization_summary

          assert_equal %w[900001 900002 900003], @reader_calls.sort_by(&:to_s)
        end

        test "an Integer DFN and its String are the same patient, and the reader is called with the String" do
          report = build_report(patient_dfns: [ 900001, "900001", 900002, "900002", 900001 ])

          summary = report.utilization_summary
          report.quarterly_summary

          assert_equal %w[900001 900002], @reader_calls.sort_by(&:to_s)
          @reader_calls.each { |dfn| assert_instance_of String, dfn }
          assert_equal 4, summary[:total_encounters]
          assert_equal 2, summary[:unique_patients]
        end

        test "the encounter gateway is never asked: the injected reader is the only source" do
          gateway_calls = 0
          RpmsStandIn.answer(EncounterGateway, :visits) do |_dfn|
            gateway_calls += 1
            []
          end

          [ build_report(scope: :facility), build_report(scope: :system) ].each do |report|
            summary_methods.each { |summary| report.public_send(summary) }
          end

          assert_equal 0, gateway_calls
          assert_empty RpmsStandIn.calls(EncounterGateway, :visits)
          assert_equal 6, @reader_calls.size
        end

        # -- failure: no partial totals ------------------------------------------

        test "a reader's raise propagates unchanged from every summary method" do
          boom = Class.new(StandardError)
          failure = boom.new("source down")
          reader = FakeGateway.new(:call, ->(dfn) { dfn.to_s == "900003" ? raise(failure) : [ enc("AMB", 2026, 2, 10) ] })

          summary_methods.each do |summary|
            error = assert_raises(boom, "#{summary} must not return partial totals") do
              Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: reader)
                             .public_send(summary)
            end
            assert_same failure, error
            assert_no_dfn error.message
          end
        end

        test "a reader's raise propagates unchanged from a facility report" do
          boom = Class.new(StandardError)
          failure = boom.new("broker timeout")
          reader = ->(dfn) { dfn.to_s == "900002" ? raise(failure) : [ enc("AMB", 2026, 2, 10) ] }

          summary_methods.each do |summary|
            error = assert_raises(boom, "#{summary} must not return partial totals") do
              Reporting::EncounterReport.new(
                patient_dfns: DFNS, period: PERIOD, scope: :facility, location_iens: [ LOCATION ], encounters_for: reader
              ).public_send(summary)
            end
            assert_same failure, error
            assert_equal "broker timeout", error.message
          end
        end

        test "a read that fails and then answers gives full totals on the same report: nothing partial is kept" do
          boom = Class.new(StandardError)
          encounters = fixture_encounters
          calls = []
          failed = false
          reader = lambda do |dfn|
            calls << dfn.to_s
            # The first patient has already been read when the second one fails.
            if dfn.to_s == "900002" && !failed
              failed = true
              raise boom, "source down"
            end
            encounters.fetch(dfn.to_s)
          end
          report = Reporting::EncounterReport.new(
            patient_dfns: DFNS, period: PERIOD, scope: :facility, location_iens: [ LOCATION ], encounters_for: reader
          )

          assert_raises(boom) { report.utilization_summary }
          assert_includes calls, "900001"

          assert_fixture_counts report
          assert_equal %w[facility 2026-01-01 2026-06-30 TOTAL 6 3], csv_row(report, "TOTAL")
          assert_equal 3, metric(report, "active_panel")[:value]

          # Once every read has answered, nothing is read again.
          reads = calls.size
          report.quarterly_summary
          report.to_csv
          assert_equal reads, calls.size
        end

        test "a read that keeps failing fails every summary on the same report" do
          boom = Class.new(StandardError)
          reader = ->(dfn) { dfn.to_s == "900002" ? raise(boom, "source down") : [ enc("AMB", 2026, 2, 10) ] }
          report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: reader)

          2.times do
            summary_methods.each { |summary| assert_raises(boom, "#{summary} must fail") { report.public_send(summary) } }
          end
        end

        test "a reader answer that is not a list raises SourceUnavailable" do
          [ nil, {}, { visit_ien: 1 }, "ERROR", "", 0, false ].each do |not_a_list|
            reader = ->(dfn) { dfn.to_s == "900003" ? not_a_list : [ enc("AMB", 2026, 2, 10) ] }

            summary_methods.each do |summary|
              error = assert_raises(Reporting::EncounterReport::SourceUnavailable, "#{not_a_list.inspect} via #{summary}") do
                Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: reader)
                               .public_send(summary)
              end
              assert_no_dfn error.message
            end
          end
        end

        test "a reader element that cannot answer class_code, period_start, status and location_ien raises SourceUnavailable" do
          at = Time.utc(2026, 2, 10, 12)
          malformed = [
            nil,
            "AMB",
            { class_code: "AMB", period_start: at, status: "finished", location_ien: LOCATION },
            [ "AMB", at, "finished", LOCATION ],
            Struct.new(:period_start, :status, :location_ien).new(at, "finished", LOCATION),
            Struct.new(:class_code, :status, :location_ien).new("AMB", "finished", LOCATION),
            Struct.new(:class_code, :period_start, :location_ien).new("AMB", at, LOCATION),
            Struct.new(:class_code, :period_start, :status).new("AMB", at, "finished"),
            Struct.new(:class_code, :period_start).new("AMB", at)
          ]

          malformed.each do |element|
            encounters = fixture_encounters
            encounters["900003"] += [ element ]

            { facility: [ LOCATION ], system: OMIT }.each do |scope, location_iens|
              summary_methods.each do |summary|
                report = build_report(scope: scope, location_iens: location_iens, encounters: encounters)
                error = assert_raises(Reporting::EncounterReport::SourceUnavailable, "#{element.class} via #{scope} #{summary}") do
                  report.public_send(summary)
                end
                assert_no_dfn error.message
              end
            end
          end
        end

        test "a malformed element fails the report even when it would not be counted" do
          # Missing status, at another location and out of period: still not a readable encounter.
          element = Struct.new(:class_code, :period_start, :location_ien).new("AMB", Time.utc(2025, 1, 1, 12), OTHER_LOCATION)
          encounters = fixture_encounters
          encounters["900001"] += [ element ]

          assert_raises(Reporting::EncounterReport::SourceUnavailable) { build_report(encounters: encounters).utilization_summary }
        end

        test "every element is validated before any is kept: an invalid element that would not be counted still fails the report" do
          at = Time.utc(2026, 2, 12, 12)
          out_of_period = Time.utc(2025, 1, 1, 12)
          uncounted_but_invalid = {
            "status, at another location" => row("AMB", at, "FINISHED", OTHER_LOCATION),
            "status, out of period" => row("AMB", out_of_period, nil, LOCATION),
            "status, undated at another location" => row("AMB", nil, :finished, OTHER_LOCATION),
            "period_start, cancelled" => row("AMB", "04/03/2026", "cancelled", LOCATION),
            "period_start, at another location" => row("AMB", "3260210", "finished", OTHER_LOCATION),
            "period_start, planned at another location" => row("AMB", 3260210, "planned", OTHER_LOCATION),
            "location_ien, cancelled" => row("AMB", at, "cancelled", "4001abc"),
            "location_ien, out of period" => row("AMB", out_of_period, "finished", 4002.9),
            "location_ien, entered in error and undated" => row("AMB", nil, "entered-in-error", 0),
            "location_ien, planned" => row("AMB", at, "planned", "")
          }

          uncounted_but_invalid.each { |label, element| assert_unreadable(label) { element } }
        end

        test "an invalid element fails the report wherever it sits in the answer and whichever patient it belongs to" do
          bad = row("AMB", Time.utc(2026, 2, 12, 12), "cancelled", "4001abc")

          DFNS.map(&:to_s).each do |dfn|
            [ :unshift, :push ].each do |position|
              encounters = fixture_encounters
              encounters[dfn] = encounters[dfn].dup.public_send(position, bad)

              summary_methods.each do |summary|
                assert_raises(Reporting::EncounterReport::SourceUnavailable, "#{position} via #{summary}") do
                  build_report(encounters: encounters).public_send(summary)
                end
              end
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
          encounters["900001"] += [ undated("AMB"), row(nil, Time.utc(2026, 2, 12, 12)),
                                    enc("AMB", 2026, 2, 20, status: "cancelled"),
                                    enc("AMB", 2026, 2, 21, location_ien: OTHER_LOCATION) ]
          encounters["900002"] += [ row("HH", nil, "finished", nil) ]

          [ build_report(encounters: encounters), build_report(scope: :system, encounters: encounters) ].each do |report|
            outputs = {
              quarterly_summary: report.quarterly_summary.inspect,
              utilization_summary: report.utilization_summary.inspect,
              program_metrics: report.program_metrics.inspect,
              to_csv: report.to_csv
            }
            outputs.each { |name, text| assert_no_dfn text, "#{name} must not carry a patient identifier" }

            facility = report.utilization_summary[:scope] == "facility"
            assert_equal (facility ? 1 : 2), report.utilization_summary[:undated_encounters]
            assert_equal 1, report.utilization_summary[:unclassified_encounters]
            assert_equal (facility ? 1 : 0), report.utilization_summary[:unlocated_encounters]
            assert_equal (facility ? 1 : 2), metric(report, "undated_encounters")[:value]
            assert_equal "1", csv_row(report, "unclassified_encounters")[4]
            assert_equal (facility ? "1" : "0"), csv_row(report, "unlocated_encounters")[4]
            assert_equal (facility ? 1 : 0), metric(report, "unlocated_encounters")[:value]
          end
        end

        test "inspect and to_s carry no patient identifier, before and after the summaries are computed" do
          encounters = fixture_encounters
          encounters["900001"] += [ undated("AMB"), row(nil, Time.utc(2026, 2, 12, 12)),
                                    row("AMB", Time.utc(2026, 2, 13, 12), "finished", nil) ]
          reports = [
            build_report(encounters: encounters),
            build_report(scope: :system, encounters: encounters),
            build_report(patient_dfns: DFNS.map(&:to_s), encounters: encounters),
            build_report(patient_dfns: [ 900002 ], scope: :system, encounters: encounters)
          ]

          reports.each do |report|
            assert_no_dfn report.inspect, "inspect must not carry a patient identifier before any read"
            assert_no_dfn report.to_s, "to_s must not carry a patient identifier before any read"
            assert_no_dfn "#{report}", "interpolation must not carry a patient identifier"

            summary_methods.each { |summary| report.public_send(summary) }

            assert_no_dfn report.inspect, "inspect must not carry a patient identifier after the summaries"
            assert_no_dfn report.to_s, "to_s must not carry a patient identifier after the summaries"
            assert_kind_of String, report.inspect
            assert_includes report.inspect, "EncounterReport"
          end
        end

        test "inspect carries no patient identifier after a failed read" do
          boom = Class.new(StandardError)
          reader = ->(dfn) { dfn.to_s == "900003" ? raise(boom, "source down") : [ enc("AMB", 2026, 2, 10) ] }
          report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, scope: :system, encounters_for: reader)

          assert_raises(boom) { report.utilization_summary }
          assert_no_dfn report.inspect
          assert_no_dfn report.to_s
        end

        # -- serialisation carries no patient identifier -------------------------

        test "as_json is exactly the scope and the period, with String keys and ISO dates" do
          facility = build_report
          system = build_report(scope: :system, period: Date.new(2026, 2, 10)..Date.new(2026, 2, 10))

          assert_equal(
            { "scope" => "facility", "period_start" => "2026-01-01", "period_end" => "2026-06-30" }, facility.as_json
          )
          assert_equal(
            { "scope" => "system", "period_start" => "2026-02-10", "period_end" => "2026-02-10" }, system.as_json
          )
          assert_equal facility.as_json, facility.as_json(only: %w[patient_dfns]), "as_json takes and ignores options"
          assert_equal facility.as_json, facility.as_json({}), "as_json takes and ignores options"
          facility.as_json.each do |key, value|
            assert_instance_of String, key
            assert_instance_of String, value
          end
          assert_empty @reader_calls, "serialising must not read the source"
        end

        test "to_json is the JSON of as_json, alone or nested in another structure" do
          report = build_report
          expected = { "scope" => "facility", "period_start" => "2026-01-01", "period_end" => "2026-06-30" }

          assert_equal expected, JSON.parse(report.to_json)
          assert_equal expected.to_json, report.to_json
          assert_equal [ expected ], JSON.parse([ report ].to_json)
          assert_equal({ "report" => expected }, JSON.parse({ report: report }.to_json))

          summary_methods.each { |summary| report.public_send(summary) }

          assert_equal expected, report.as_json
          assert_equal expected, JSON.parse(report.to_json)
          assert_equal [ expected ], JSON.parse([ report ].to_json)
        end

        test "as_json, to_json and to_yaml carry no patient identifier, before and after the summaries are computed" do
          encounters = fixture_encounters
          encounters["900001"] += [ undated("AMB"), row(nil, Time.utc(2026, 2, 12, 12)),
                                    row("AMB", Time.utc(2026, 2, 13, 12), "finished", nil) ]
          reports = [
            build_report(encounters: encounters),
            build_report(scope: :system, encounters: encounters),
            build_report(patient_dfns: DFNS.map(&:to_s), encounters: encounters),
            build_report(patient_dfns: [ 900002 ], scope: :system, encounters: encounters)
          ]

          reports.each do |report|
            assert_no_dfn_serialised report, "before any read"

            summary_methods.each { |summary| report.public_send(summary) }

            assert_no_dfn_serialised report, "after the summaries"
          end
        end

        test "as_json, to_json and to_yaml carry no patient identifier after a failed read" do
          boom = Class.new(StandardError)
          reader = ->(dfn) { dfn.to_s == "900003" ? raise(boom, "source down") : [ enc("AMB", 2026, 2, 10) ] }
          [ { scope: :system }, { scope: :facility, location_iens: [ LOCATION ] } ].each do |scoping|
            report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, encounters_for: reader, **scoping)

            assert_raises(boom) { report.utilization_summary }
            assert_no_dfn_serialised report, "after a failed read"
            assert_equal(
              { "scope" => scoping[:scope].to_s, "period_start" => "2026-01-01", "period_end" => "2026-06-30" },
              report.as_json
            )
          end
        end

        # -- the caller's DFN Strings are copied ---------------------------------

        test "a DFN String the caller mutates after construction does not change what the reader is called with" do
          first = +"900001"
          second = +"900002"
          report = build_report(patient_dfns: [ first, second, 900003 ])

          first.replace("999999")
          second << "9"
          report.utilization_summary
          report.quarterly_summary

          assert_equal %w[900001 900002 900003], @reader_calls.sort
          assert_fixture_counts report
        end

        test "a DFN String mutated between two summaries does not cause another read or change the totals" do
          given = +"900001"
          report = build_report(patient_dfns: [ given ])

          before = report.utilization_summary
          given.replace("900002")

          assert_equal before, report.utilization_summary
          assert_equal 2, report.utilization_summary[:total_encounters]
          report.to_csv
          assert_equal %w[900001], @reader_calls
        end

        test "the DFN String the reader receives is frozen, whether the caller gave a String or an Integer" do
          report = build_report(patient_dfns: [ +"900001", 900002, "900003" ])

          report.utilization_summary

          assert_equal 3, @reader_calls.size
          @reader_calls.each do |dfn|
            assert_instance_of String, dfn
            assert_predicate dfn, :frozen?, "the reader must not be able to change the report's DFN"
          end
        end

        test "the caller's own DFN String is left as given: not frozen and not the object the reader receives" do
          given = +"900001"
          report = build_report(patient_dfns: [ given ])

          report.utilization_summary

          assert_not_predicate given, :frozen?
          assert_equal "900001", given
          assert_not_same given, @reader_calls.first
        end

        # -- each field of an element is read once -------------------------------

        test "each field of every element is read exactly once per report, counted or not, across every summary" do
          { facility: [ LOCATION ], system: OMIT }.each do |scope, location_iens|
            elements = [
              counting("AMB", Time.utc(2026, 2, 10, 12), "finished", LOCATION),
              counting("HH", Time.utc(2026, 4, 15, 12), "finished", LOCATION),
              counting("AMB", Time.utc(2026, 2, 11, 12), "cancelled", LOCATION),
              counting("AMB", Time.utc(2026, 2, 12, 12), "finished", OTHER_LOCATION),
              counting("AMB", Time.utc(2025, 12, 31, 12), "finished", LOCATION),
              counting("AMB", nil, "finished", LOCATION),
              counting(nil, Time.utc(2026, 2, 13, 12), "finished", LOCATION),
              counting("AMB", Time.utc(2026, 2, 14, 12), "finished", nil)
            ]
            report = build_report(patient_dfns: [ 900001 ], scope: scope, location_iens: location_iens,
                                  encounters: { "900001" => elements })

            2.times { summary_methods.each { |summary| report.public_send(summary) } }

            elements.each_with_index do |element, index|
              assert_equal(
                { class_code: 1, period_start: 1, status: 1, location_ien: 1 }, element.reads,
                "element #{index} of a #{scope} report must have each field read exactly once"
              )
            end
          end
        end

        test "an element whose status answers finished first and something else afterwards is counted as finished" do
          %w[cancelled planned entered-in-error].each do |later|
            { facility: [ LOCATION ], system: OMIT }.each do |scope, location_iens|
              encounters = fixture_encounters
              encounters["900003"] += [ changing(status: [ "finished", later ]) ]
              report = build_report(scope: scope, location_iens: location_iens, encounters: encounters)

              summary = report.utilization_summary

              assert_equal 7, summary[:total_encounters], "finished then #{later} in a #{scope} report"
              assert_equal 5, summary[:by_class]["AMB"][:encounters]
              assert_equal "7", csv_row(report, "TOTAL")[4]
            end
          end
        end

        test "an element whose status answers cancelled first and finished afterwards is not counted" do
          { facility: [ LOCATION ], system: OMIT }.each do |scope, location_iens|
            encounters = fixture_encounters
            encounters["900003"] += [ changing(status: %w[cancelled finished]) ]
            report = build_report(scope: scope, location_iens: location_iens, encounters: encounters)

            assert_fixture_counts report
            assert_equal 0, report.utilization_summary[:undated_encounters]
          end
        end

        test "an element whose status is unreadable first and finished afterwards fails the report" do
          [ nil, "FINISHED", :finished ].each do |first|
            assert_unreadable("status #{first.inspect} then finished") { changing(status: [ first, "finished" ]) }
          end
        end

        test "an element whose period_start changes after the first read is placed by its first answer" do
          inside = Time.utc(2026, 2, 15, 12)
          outside = Time.utc(2025, 12, 31, 12)

          counted = fixture_encounters
          counted["900003"] += [ changing(period_start: [ inside, outside ]) ]
          report = build_report(encounters: counted)
          assert_equal 7, report.utilization_summary[:total_encounters]
          assert_equal 4, report.quarterly_summary[:rows].first[:encounters]
          assert_equal 0, report.utilization_summary[:undated_encounters]

          counted = fixture_encounters
          counted["900003"] += [ changing(period_start: [ inside, nil ]) ]
          report = build_report(encounters: counted)
          assert_equal 7, report.utilization_summary[:total_encounters]
          assert_equal 0, report.utilization_summary[:undated_encounters]

          left_out = fixture_encounters
          left_out["900003"] += [ changing(period_start: [ outside, inside ]) ]
          assert_fixture_counts build_report(encounters: left_out)

          undated_first = fixture_encounters
          undated_first["900003"] += [ changing(period_start: [ nil, inside ]) ]
          report = build_report(encounters: undated_first)
          assert_fixture_counts report
          assert_equal 1, report.utilization_summary[:undated_encounters]
        end

        test "an element whose period_start is unreadable first and a time afterwards fails the report" do
          assert_unreadable("String then Time") { changing(period_start: [ "2026-02-15", Time.utc(2026, 2, 15, 12) ]) }
          assert_unreadable("Integer then nil") { changing(period_start: [ 3260215, nil ]) }
        end

        test "an element whose location_ien changes after the first read is placed by its first answer" do
          here_first = fixture_encounters
          here_first["900003"] += [ changing(location_ien: [ LOCATION, OTHER_LOCATION ]) ]
          report = build_report(encounters: here_first)
          assert_equal 7, report.utilization_summary[:total_encounters]
          assert_equal 0, report.utilization_summary[:unlocated_encounters]

          here_then_none = fixture_encounters
          here_then_none["900003"] += [ changing(location_ien: [ LOCATION, nil ]) ]
          report = build_report(encounters: here_then_none)
          assert_equal 7, report.utilization_summary[:total_encounters]
          assert_equal 0, report.utilization_summary[:unlocated_encounters]

          elsewhere_first = fixture_encounters
          elsewhere_first["900003"] += [ changing(location_ien: [ OTHER_LOCATION, LOCATION ]) ]
          report = build_report(encounters: elsewhere_first)
          assert_fixture_counts report
          assert_equal 0, report.utilization_summary[:unlocated_encounters]

          none_first = fixture_encounters
          none_first["900003"] += [ changing(location_ien: [ nil, LOCATION ]) ]
          report = build_report(encounters: none_first)
          assert_fixture_counts report
          assert_equal 1, report.utilization_summary[:unlocated_encounters]
        end

        test "an element whose class_code changes after the first read is counted as its first answer" do
          encounters = fixture_encounters
          encounters["900003"] += [ changing(class_code: %w[AMB HH]) ]
          report = build_report(encounters: encounters)
          assert_equal 5, report.utilization_summary[:by_class]["AMB"][:encounters]
          assert_equal 2, report.utilization_summary[:by_class]["HH"][:encounters]
          assert_equal 0, report.utilization_summary[:unclassified_encounters]

          encounters = fixture_encounters
          encounters["900003"] += [ changing(class_code: [ nil, "AMB" ]) ]
          report = build_report(encounters: encounters)
          assert_fixture_counts report
          assert_equal 1, report.utilization_summary[:unclassified_encounters]
        end

        # -- an answer that only claims to be a list -----------------------------

        test "an answer whose to_ary returns nil or a String raises SourceUnavailable, not NoMethodError" do
          [ nil, "ERROR", "" ].each do |not_an_array|
            answer = Object.new
            answer.define_singleton_method(:to_ary) { not_an_array }
            reader = ->(dfn) { dfn.to_s == "900003" ? answer : [ enc("AMB", 2026, 2, 10) ] }

            [ { scope: :system }, { scope: :facility, location_iens: [ LOCATION ] } ].each do |scoping|
              summary_methods.each do |summary|
                label = "to_ary answering #{not_an_array.inspect} via #{scoping[:scope]} #{summary}"
                report = Reporting::EncounterReport.new(patient_dfns: DFNS, period: PERIOD, encounters_for: reader, **scoping)

                error = assert_raises(Reporting::EncounterReport::SourceUnavailable, label) { report.public_send(summary) }
                assert_no_dfn error.message
                assert_no_dfn report.inspect
              end
            end
          end
        end

        test "an answer whose to_ary returns a real Array is still read as that list" do
          list = [ enc("AMB", 2026, 2, 10), enc("HH", 2026, 4, 15) ]
          answer = Object.new
          answer.define_singleton_method(:to_ary) { list }
          report = Reporting::EncounterReport.new(patient_dfns: [ 900001 ], period: PERIOD, scope: :system,
                                                  encounters_for: ->(_dfn) { answer })

          assert_equal 2, report.utilization_summary[:total_encounters]
        end

        private

        LOCATION = 4001
        OTHER_LOCATION = 4002
        OMIT = Object.new.freeze
        UNDATED_LABEL = "Encounters with no date (not counted)"
        UNCLASSIFIED_LABEL = "Encounters with no recognised class (not counted)"
        UNLOCATED_LABEL = "Encounters with no location (not counted)"
        # What a reader element must answer. Used where Encounter would cast
        # or refuse the value under test (a nil or Symbol class, an odd status).
        Row = Struct.new(:class_code, :period_start, :status, :location_ien)

        def summary_methods = %i[quarterly_summary utilization_summary program_metrics to_csv]

        def enc(class_code, *time_parts, status: "finished", location_ien: LOCATION)
          Encounter.new(class_code: class_code, period_start: Time.utc(*time_parts, *([ 12 ] if time_parts.size == 3)),
                        status: status, location_ien: location_ien)
        end

        def undated(class_code)
          Encounter.new(class_code: class_code, period_start: nil, status: "finished", location_ien: LOCATION)
        end

        def row(class_code, period_start, status = "finished", location_ien = LOCATION)
          Row.new(class_code, period_start, status, location_ien)
        end

        # One element the report must refuse, added to an otherwise good answer:
        # every summary of a facility and of a system report fails closed. The
        # block builds the element afresh for each report, so an element that
        # answers differently on later reads gives every report its first answer.
        def assert_unreadable(label)
          { facility: [ LOCATION ], system: OMIT }.each do |scope, location_iens|
            summary_methods.each do |summary|
              encounters = fixture_encounters
              encounters["900003"] += [ yield ]
              report = build_report(scope: scope, location_iens: location_iens, encounters: encounters)

              error = assert_raises(Reporting::EncounterReport::SourceUnavailable, "#{label} via #{scope} #{summary}") do
                report.public_send(summary)
              end
              assert_no_dfn error.message
            end
          end
        end

        def relocate(encounter, location_ien)
          Encounter.new(class_code: encounter.class_code, period_start: encounter.period_start,
                        status: encounter.status, location_ien: location_ien)
        end

        def fixture_encounters
          FIXTURE.transform_values { |visits| visits.map { |class_code, date| enc(class_code, *date) } }
        end

        # A report over injected encounters, keyed by DFN string. Every reader
        # call is recorded in @reader_calls. A facility report covers LOCATION
        # unless told otherwise; a system report is given no locations.
        def build_report(patient_dfns: DFNS, period: PERIOD, scope: :facility, encounters: fixture_encounters,
                         location_iens: (scope == :facility ? [ LOCATION ] : OMIT))
          calls = @reader_calls
          reader = lambda do |dfn|
            calls << dfn
            encounters.fetch(dfn.to_s, [])
          end
          options = { patient_dfns: patient_dfns, period: period, scope: scope, encounters_for: reader }
          options[:location_iens] = location_iens unless location_iens.equal?(OMIT)
          Reporting::EncounterReport.new(**options)
        end

        # The 3-patient Q1/Q2 AMB+HH numbers, whatever else the reader answered.
        def assert_fixture_counts(report)
          summary = report.utilization_summary
          assert_equal 6, summary[:total_encounters]
          assert_equal 3, summary[:unique_patients]
          assert_equal(
            { "AMB" => { encounters: 4, unique_patients: 3 }, "HH" => { encounters: 2, unique_patients: 2 } },
            summary[:by_class]
          )
          assert_equal(
            [
              { quarter: "2026-Q1", class_code: "AMB", encounters: 3, unique_patients: 3 },
              { quarter: "2026-Q2", class_code: "AMB", encounters: 1, unique_patients: 1 },
              { quarter: "2026-Q2", class_code: "HH", encounters: 2, unique_patients: 2 }
            ],
            report.quarterly_summary[:rows]
          )
          assert_equal 3, metric(report, "active_panel")[:value]
        end

        def metric(report, name)
          found = report.program_metrics.find { |candidate| candidate[:name] == name }
          assert_not_nil found, "no #{name} metric"
          found
        end

        def csv_row(report, class_code)
          found = CSV.parse(report.to_csv).find { |line| line[3] == class_code }
          assert_not_nil found, "no #{class_code} row in the CSV"
          found
        end

        def assert_no_dfn(text, message = nil)
          DFNS.each { |dfn| assert_not_includes text, dfn.to_s, message }
        end

        # A reader element that counts how often each field is read and may
        # answer differently on later reads: each field takes the list of its
        # answers in order, the last one repeating.
        class ScriptedRow
          attr_reader :reads

          def initialize(class_code:, period_start:, status:, location_ien:)
            @answers = { class_code: class_code, period_start: period_start, status: status, location_ien: location_ien }
            @reads = Hash.new(0)
          end

          %i[class_code period_start status location_ien].each do |field|
            define_method(field) do
              answers = @answers.fetch(field)
              answer = answers[[ @reads[field], answers.size - 1 ].min]
              @reads[field] += 1
              answer
            end
          end
        end

        # An element answering the same every time, counting its reads.
        def counting(class_code, period_start, status, location_ien)
          ScriptedRow.new(class_code: [ class_code ], period_start: [ period_start ], status: [ status ],
                          location_ien: [ location_ien ])
        end

        # A finished AMB visit at LOCATION on 2026-02-15, except for the
        # fields given as [first answer, later answer].
        def changing(**scripted)
          defaults = { class_code: [ "AMB" ], period_start: [ Time.utc(2026, 2, 15, 12) ], status: [ "finished" ],
                       location_ien: [ LOCATION ] }
          ScriptedRow.new(**defaults.merge(scripted))
        end

        # as_json, to_json and to_yaml of the report, alone and nested.
        def assert_no_dfn_serialised(report, moment)
          {
            "as_json" => report.as_json.inspect, "to_json" => report.to_json, "to_yaml" => report.to_yaml,
            "nested to_json" => { report: [ report ] }.to_json, "nested to_yaml" => [ report ].to_yaml
          }.each do |name, text|
            assert_kind_of String, text
            assert_no_dfn text, "#{name} must not carry a patient identifier #{moment}"
          end
        end
      end
    end
  end
end
