# frozen_string_literal: true

require "csv"

# Encounter and utilization reporting (#335). The report takes its encounters
# through the constructor (encounters_for:), which is required: there is no
# default RPMS reader, so no gateway is stubbed and no app class is touched.
# Synthetic DFNs only.

module EncounterReportingWorld
  # What the report reads from an encounter. A plain value, so a blank or
  # unrecognised class reaches the report as given.
  ReportEncounter = Struct.new(:class_code, :period_start, :status, :location_ien)

  class ReadFailure < StandardError; end

  SUMMARIES = %i[quarterly_summary utilization_summary program_metrics to_csv].freeze

  def add_report_encounters(table)
    @report_encounters ||= Hash.new { |hash, dfn| hash[dfn] = [] }
    table.hashes.each do |row|
      date = row["date"].to_s.empty? ? nil : Date.iso8601(row["date"])
      @report_encounters[row["patient"]] << ReportEncounter.new(
        row["class"].to_s.empty? ? nil : row["class"],
        (Time.utc(date.year, date.month, date.day, 12) if date),
        row.fetch("status"),
        (Integer(row.fetch("location")) unless row.fetch("location").empty?)
      )
    end
  end

  def encounter_report_csv_row(class_code)
    row = CSV.parse(@encounter_report.to_csv, headers: true).find { |candidate| candidate["class_code"] == class_code }
    refute_nil row, "no #{class_code} row in the CSV"
    row
  end
end
World(EncounterReportingWorld)

Given("synthetic encounters for {int} patients across Q1 and Q2 with classes {string} and {string}:") do |count, first_class, second_class, table|
  add_report_encounters(table)
  @report_patient_dfns = @report_encounters.keys.map { |dfn| Integer(dfn) }

  assert_equal count, @report_patient_dfns.size
  assert_equal [ first_class, second_class ].sort, table.hashes.map { |row| row["class"] }.uniq.sort
  assert_equal [ "finished" ], table.hashes.map { |row| row["status"] }.uniq
end

Given("these further synthetic encounters:") do |table|
  add_report_encounters(table)
  assert_equal @report_patient_dfns.map(&:to_s).sort, @report_encounters.keys.sort
end

Given("the encounter reporting period is {string} to {string}") do |first_day, last_day|
  @report_period = Date.iso8601(first_day)..Date.iso8601(last_day)
end

Given("the reporting facility locations are {string}") do |iens|
  @report_location_iens = iens.split(",").map { |ien| Integer(ien.strip) }
end

Given("the encounter read fails for patient {string}") do |dfn|
  @report_failing_dfn = dfn
end

# A facility report is given its locations; a system report must not be.
When("I run the encounter report with {string} scope") do |scope|
  encounters = @report_encounters
  failing = @report_failing_dfn
  reader = lambda do |dfn|
    raise EncounterReportingWorld::ReadFailure, "encounter source down" if dfn.to_s == failing

    encounters.fetch(dfn.to_s, [])
  end
  options = { patient_dfns: @report_patient_dfns, period: @report_period, scope: scope.to_sym, encounters_for: reader }
  options[:location_iens] = @report_location_iens if scope == "facility"
  @encounter_report = Lakeraven::EHR::Reporting::EncounterReport.new(**options)
end

Then("every encounter summary should fail with the read failure") do
  @encounter_report_answers = []
  EncounterReportingWorld::SUMMARIES.each do |summary|
    error = assert_raises(EncounterReportingWorld::ReadFailure, "#{summary} must fail") do
      @encounter_report_answers << @encounter_report.public_send(summary)
    end
    assert_equal "encounter source down", error.message
    @report_patient_dfns.each { |dfn| refute_includes error.message, dfn.to_s }
  end
end

Then("every encounter summary should fail because the encounter source is unreadable") do
  @encounter_report_answers = []
  EncounterReportingWorld::SUMMARIES.each do |summary|
    error = assert_raises(Lakeraven::EHR::Reporting::EncounterReport::SourceUnavailable, "#{summary} must fail") do
      @encounter_report_answers << @encounter_report.public_send(summary)
    end
    @report_patient_dfns.each { |dfn| refute_includes error.message, dfn.to_s }
  end
end

Then("no encounter totals should be shown") do
  assert_empty @encounter_report_answers
end

Then("the report should show {int} undated encounters and {int} unclassified encounters") do |undated, unclassified|
  [ @encounter_report.utilization_summary, @encounter_report.quarterly_summary ].each do |summary|
    assert_equal undated, summary[:undated_encounters]
    assert_equal unclassified, summary[:unclassified_encounters]
  end
end

Then("the report should show {int} unlocated encounters") do |unlocated|
  [ @encounter_report.utilization_summary, @encounter_report.quarterly_summary ].each do |summary|
    assert_equal unlocated, summary[:unlocated_encounters]
  end
end

Then("the last CSV row should show {int} unlocated encounters") do |unlocated|
  last = CSV.parse(@encounter_report.to_csv).last
  assert_equal [ "unlocated_encounters", unlocated.to_s, "not available" ], last.last(3)
  assert_equal "unclassified_encounters", CSV.parse(@encounter_report.to_csv)[-2][3]
end

Then("the encounter report should not show any patient identifier when inspected") do
  [ @encounter_report.inspect, @encounter_report.to_s ].each do |text|
    @report_patient_dfns.each { |dfn| refute_includes text, dfn.to_s }
  end
end

Then("the CSV export should show {int} undated encounters and {int} unclassified encounters") do |undated, unclassified|
  { "undated_encounters" => undated, "unclassified_encounters" => unclassified }.each do |class_code, count|
    row = encounter_report_csv_row(class_code)
    assert_equal count, Integer(row["encounters"])
    assert_equal "not available", row["unique_patients"]
  end
end

When("I export the utilization summary as CSV") do
  @encounter_report_csv = @encounter_report.to_csv
end

Then("the quarterly encounter summary should be:") do |table|
  expected = table.hashes.map do |row|
    {
      quarter: row["quarter"], class_code: row["class_code"],
      encounters: Integer(row["encounters"]), unique_patients: Integer(row["unique_patients"])
    }
  end
  assert_equal expected, @encounter_report.quarterly_summary[:rows]
end

Then("the utilization summary should show {int} total encounters") do |count|
  assert_equal count, @encounter_report.utilization_summary[:total_encounters]
end

Then("the utilization summary should show {int} unique patients") do |count|
  assert_equal count, @encounter_report.utilization_summary[:unique_patients]
end

Then("the utilization summary by class should be:") do |table|
  expected = table.hashes.to_h do |row|
    [ row["class_code"], { encounters: Integer(row["encounters"]), unique_patients: Integer(row["unique_patients"]) } ]
  end
  assert_equal expected, @encounter_report.utilization_summary[:by_class]
end

Then("the program metrics should include {string} with value {int}") do |name, value|
  metric = @encounter_report.program_metrics.find { |candidate| candidate[:name] == name }
  refute_nil metric, "no #{name} metric"
  assert_equal value, metric[:value]
  refute_empty metric[:label].to_s
end

Then("the program metrics should include encounter volume for class {string} with value {int}") do |class_code, value|
  metric = @encounter_report.program_metrics.find do |candidate|
    candidate[:name] == "encounter_volume" && candidate[:class_code] == class_code
  end
  refute_nil metric, "no encounter_volume metric for #{class_code}"
  assert_equal value, metric[:value]
  assert_equal "Encounter volume: #{class_code}", metric[:label]
end

Then("every program metric should be labelled with scope {string}") do |scope|
  metrics = @encounter_report.program_metrics
  refute_empty metrics
  metrics.each { |metric| assert_equal scope, metric[:scope], "#{metric[:name]} must carry its scope" }
end

Then("the quarterly encounter summary should be labelled with scope {string}") do |scope|
  assert_equal scope, @encounter_report.quarterly_summary[:scope]
end

Then("the utilization summary should be labelled with scope {string}") do |scope|
  assert_equal scope, @encounter_report.utilization_summary[:scope]
end

Then("the quarterly encounter summary should name demographic bands as {string}") do |text|
  assert_equal text, @encounter_report.quarterly_summary[:demographic_bands]
end

Then("the utilization summary should name demographic bands as {string}") do |text|
  assert_equal text, @encounter_report.utilization_summary[:demographic_bands]
end

Then("the program metrics should include {string} with text {string}") do |name, text|
  metric = @encounter_report.program_metrics.find { |candidate| candidate[:name] == name }
  refute_nil metric, "no #{name} metric"
  assert_equal text, metric[:value]
end

Then("no demographic band should be reported as zero or blank") do
  metric = @encounter_report.program_metrics.find { |candidate| candidate[:name] == "demographic_bands" }
  refute_nil metric, "no demographic_bands metric"
  values = [
    @encounter_report.quarterly_summary[:demographic_bands],
    @encounter_report.utilization_summary[:demographic_bands],
    metric[:value]
  ]
  values.each do |value|
    assert_instance_of String, value
    refute_includes [ "", "0" ], value.strip
  end
end

Then("the CSV export should name demographic bands as {string}") do |text|
  row = CSV.parse(@encounter_report.to_csv, headers: true).find { |candidate| candidate["class_code"] == "demographic_bands" }
  refute_nil row, "no demographic_bands row in the CSV"
  assert_equal text, row["encounters"]
  assert_equal text, row["unique_patients"]
end

Then("the CSV header should be {string}") do |header|
  assert_equal header, @encounter_report_csv.lines.first.chomp
end

Then("the CSV {string} row should match the utilization summary totals") do |label|
  summary = @encounter_report.utilization_summary
  row = CSV.parse(@encounter_report_csv, headers: true).find { |candidate| candidate["class_code"] == label }
  refute_nil row, "no #{label} row in the CSV"
  assert_equal summary[:total_encounters], Integer(row["encounters"])
  assert_equal summary[:unique_patients], Integer(row["unique_patients"])
  assert_equal summary[:scope], row["scope"]
  assert_equal summary[:period_start].iso8601, row["period_start"]
  assert_equal summary[:period_end].iso8601, row["period_end"]
end

Then("each CSV class row should match the utilization summary by class") do
  by_class = @encounter_report.utilization_summary[:by_class]
  rows = CSV.parse(@encounter_report_csv, headers: true)
  class_rows = rows.reject { |row| %w[TOTAL demographic_bands undated_encounters unclassified_encounters unlocated_encounters].include?(row["class_code"]) }

  assert_equal by_class.keys.sort, class_rows.map { |row| row["class_code"] }
  class_rows.each do |row|
    assert_equal by_class[row["class_code"]][:encounters], Integer(row["encounters"])
    assert_equal by_class[row["class_code"]][:unique_patients], Integer(row["unique_patients"])
  end
end

Then("the CSV export should not contain any patient identifier") do
  @report_patient_dfns.each { |dfn| refute_includes @encounter_report_csv, dfn.to_s }
end

# A report handed to a logger, a job argument or a JSON response is only its
# scope and period: never the panel or the visits it read.
Then("the encounter report should not show any patient identifier when serialised") do
  expected = {
    "scope" => @encounter_report.utilization_summary[:scope],
    "period_start" => @report_period.begin.iso8601, "period_end" => @report_period.end.iso8601
  }
  assert_equal expected, @encounter_report.as_json
  assert_equal expected, JSON.parse(@encounter_report.to_json)
  [ @encounter_report.as_json.inspect, @encounter_report.to_json, @encounter_report.to_yaml ].each do |text|
    @report_patient_dfns.each { |dfn| refute_includes text, dfn.to_s }
  end
end
