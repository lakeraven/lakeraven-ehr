# frozen_string_literal: true

require "csv"

# Encounter and utilization reporting (#335). The report takes its encounters
# through the constructor (encounters_for:), so no gateway is stubbed and no
# app class is touched. Synthetic DFNs only.

Given("synthetic encounters for {int} patients across Q1 and Q2 with classes {string} and {string}:") do |count, first_class, second_class, table|
  @report_encounters = Hash.new { |hash, dfn| hash[dfn] = [] }
  table.hashes.each do |row|
    date = Date.iso8601(row["date"])
    @report_encounters[row["patient"]] << Lakeraven::EHR::Encounter.new(
      class_code: row["class"], period_start: Time.utc(date.year, date.month, date.day, 12), status: "finished"
    )
  end
  @report_patient_dfns = @report_encounters.keys.map { |dfn| Integer(dfn) }

  assert_equal count, @report_patient_dfns.size
  assert_equal [ first_class, second_class ].sort, table.hashes.map { |row| row["class"] }.uniq.sort
end

Given("the encounter reporting period is {string} to {string}") do |first_day, last_day|
  @report_period = Date.iso8601(first_day)..Date.iso8601(last_day)
end

When("I run the encounter report with {string} scope") do |scope|
  encounters = @report_encounters
  @encounter_report = Lakeraven::EHR::Reporting::EncounterReport.new(
    patient_dfns: @report_patient_dfns,
    period: @report_period,
    scope: scope.to_sym,
    encounters_for: ->(dfn) { encounters.fetch(dfn.to_s, []) }
  )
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
  class_rows = rows.reject { |row| %w[TOTAL demographic_bands].include?(row["class_code"]) }

  assert_equal by_class.keys.sort, class_rows.map { |row| row["class_code"] }
  class_rows.each do |row|
    assert_equal by_class[row["class_code"]][:encounters], Integer(row["encounters"])
    assert_equal by_class[row["class_code"]][:unique_patients], Integer(row["unique_patients"])
  end
end

Then("the CSV export should not contain any patient identifier") do
  @report_patient_dfns.each { |dfn| refute_includes @encounter_report_csv, dfn.to_s }
end
