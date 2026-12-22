# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Lab Observation edges (#1025): midnight release, left-out reports, stable ids, date-bounded reads.
    class FhirLabObservationsLimitsTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      GLUCOSE = { name: "GLUCOSE", value: "90", units: "mg/dL", loinc: "2345-7" }.freeze

      def row(collected:, tests:, released_at: collected + 6.hours)
        { area: "CH", collected_at: collected, specimen_ien: 72, specimen: "SERUM", accession: nil,
          tests: tests.map(&:dup), text: [ "REPORT" ], released_at: released_at, status: :final }
      end

      def answer_labs(rows)
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) do |_dfn, from:, to: Date.today|
          rows.select { |r| r[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
        end
      end

      setup do
        setup_smart_auth
        answer_labs([ row(collected: Time.new(2026, 10, 1, 8, 30), tests: [ GLUCOSE ]) ])
      end

      teardown { teardown_smart_auth }

      def search(query = "")
        get "/lakeraven-ehr/Observation?patient=1&category=laboratory#{query}", headers: @headers
        assert_response :ok, response.body
        entries = JSON.parse(response.body).fetch("entry", [])
        [ entries.select { |e| e.dig("search", "mode") == "match" }.map { |e| e["resource"] },
          entries.select { |e| e.dig("search", "mode") == "outcome" }.map { |e| e["resource"] } ]
      end

      def rpms_from = RpmsStandIn.calls(RpmsRpc::Lab, :results).last[:kwargs][:from].to_date

      test "a midnight release date has no issued; a timed one does" do
        answer_labs([ row(collected: Time.new(2026, 10, 1, 8), tests: [ GLUCOSE ], released_at: Time.new(2026, 10, 2)),
                      row(collected: Time.new(2026, 9, 1, 8), tests: [ GLUCOSE ]) ])
        midnight, timed = search.first
        refute midnight.key?("issued")
        assert_equal Time.new(2026, 9, 1, 14).iso8601, timed["issued"]
      end

      test "a text-only report or withheld test adds one incomplete outcome; nothing left out adds none" do
        assert_empty search.last
        answer_labs([ row(collected: Time.new(2026, 10, 1, 8), tests: []),
                      row(collected: Time.new(2026, 9, 1, 8), tests: [ GLUCOSE, GLUCOSE.merge(value: "canc") ]) ])
        matches, outcomes = search
        assert_equal 1, matches.size
        issue = outcomes.sole["issue"].sole
        assert_equal %w[warning incomplete], issue.values_at("severity", "code")
        assert_match(/not shown/, issue["diagnostics"])
      end

      test "a pending report is not served but adds one incomplete outcome" do
        answer_labs([ row(collected: Time.new(2026, 10, 1, 8), tests: [ GLUCOSE ], released_at: nil).merge(status: :pending) ])
        matches, outcomes = search
        assert_empty matches
        assert_equal "Some lab reports or results are not shown here.", outcomes.sole["issue"].sole["diagnostics"]
      end

      test "an Observation id does not move when a sibling test appears in front" do
        before = search.first.sole["id"]
        answer_labs([ row(collected: Time.new(2026, 10, 1, 8, 30), tests: [ GLUCOSE.merge(name: "SODIUM"), GLUCOSE ]) ])
        assert_equal before, search.first.find { |r| r.dig("code", "text") == "GLUCOSE" }["id"]
      end

      test "a date lower bound narrows the RPMS read, with margin, floor and today as limits" do
        { "ge2026-09-10" => Date.new(2026, 9, 8), "ge2026-01-01&date=gt2026-09-10" => Date.new(2026, 9, 8),
          "eq2026-09-10,lt2026-01-01" => Date.new(1900, 1, 1), "le2026-09-10" => Date.new(1900, 1, 1),
          "sa2999-01-01" => SiteTime.today }.each do |date, from|
          search("&date=#{date}")
          assert_equal from, rpms_from, date
        end
        get "/lakeraven-ehr/Specimen", params: { patient: "1" }, headers: @headers
        assert_equal Date.new(1900, 1, 1), rpms_from
      end
    end
  end
end
