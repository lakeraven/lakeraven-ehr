# frozen_string_literal: true

require "test_helper"
require "nokogiri"
require_relative "../../../support/patient_banner_test_helper"

module Lakeraven
  module EHR
    # A patient's released lab results in the chart (#1337), read from RPMS
    # through RpmsRpc::Lab.results. The stand-in answers that read here;
    # features/labs/lab_results.feature says the same in the issue's words.
    # Only released results are shown, and a read that failed never reads as
    # "no results".
    class LabResultsControllerTest < ActionDispatch::IntegrationTest
      include PatientBannerTestHelper

      DFN = "3"
      OTHER_DFN = "2"
      LABS = "#{MOUNT}/patients/#{DFN}/labs".freeze
      TODAY = Date.new(2026, 12, 1)

      GLUCOSE = { test_ien: 175, name: "GLUCOSE", value: "182", flag: "H", units: "mg/dL", range: "70-110", loinc: "2345-7" }.freeze
      POTASSIUM = { test_ien: 177, name: "POTASSIUM", value: "4.1", flag: nil, units: "mmol/L", range: "3.5-5.1", loinc: "2823-3" }.freeze
      CREATININE = { test_ien: 173, name: "CREATININE", value: "0.4", flag: "L*", units: "mg/dL", range: "0.6-1.3", loinc: "2160-0" }.freeze
      A1C = { test_ien: 97, name: "A1C", value: nil, flag: nil, units: nil, range: nil, loinc: nil }.freeze

      def self.specimen(collected:, released:, tests:, status: released ? :final : :pending)
        { area: "CH", collected_at: Time.new(*collected, 8, 0), specimen_ien: 72, specimen: "SERUM",
          accession: "CH #{collected.join}", provider: "PROVIDER,TEST", tests: tests.map(&:dup),
          text: released ? [ "Report Released Date/Time: #{format('%02d/%02d/%04d', collected[1], collected[2], collected[0])}" ] : [],
          released_at: released && Time.new(*released, 14, 0), status: status }
      end

      # Newest first, as RPMS answers: a pending A1C, a released glucose with
      # a critical-low creatinine, and a released potassium.
      SPECIMENS = [
        specimen(collected: [ 2026, 11, 20 ], released: nil, tests: [ A1C ]),
        specimen(collected: [ 2026, 11, 2 ], released: [ 2026, 11, 2 ], tests: [ GLUCOSE, CREATININE ]),
        specimen(collected: [ 2026, 10, 1 ], released: [ 2026, 10, 1 ], tests: [ POTASSIUM ])
      ].freeze

      setup do
        travel_to Time.zone.local(2026, 12, 1, 12, 0, 0)
        enable_forgery_protection!
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! do |rpms|
          LakeravenDemoSeeds.seed(rpms)
          answer_results(SPECIMENS)
        end
        sign_in_clinician!
        open_patient_context!(DFN)
      end

      teardown do
        travel_back
        restore_forgery_protection!
        teardown_oauth!
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      # RpmsRpc::Lab.results answers the specimens collected in the asked
      # range, as RPMS would, newest first.
      def answer_results(specimens)
        RpmsStandIn.answer(RpmsRpc::Lab, :results, DFN) do |_dfn, from:, to: Date.today|
          specimens.select { |s| s[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
        end
      end

      def lab_calls = RpmsStandIn.calls(RpmsRpc::Lab, :results)

      def doc = Nokogiri::HTML(response.body)

      def result_rows = doc.css("#lab-results [data-test]")

      def row_for(test_name) = result_rows.find { |r| r["data-test"] == test_name }

      # --- the range ---

      test "with no range, RPMS is asked for the last 90 days" do
        get LABS

        assert_response :ok
        assert_equal 1, lab_calls.size
        call = lab_calls.first
        assert_equal DFN, call[:args].first.to_s
        assert_equal TODAY - 90, call[:kwargs][:from].to_date
        assert_equal TODAY, call[:kwargs][:to].to_date
      end

      test "an explicit range is passed through to RPMS" do
        get LABS, params: { from: "2026-10-01", to: "2026-10-31" }

        assert_response :ok
        call = lab_calls.first
        assert_equal Date.new(2026, 10, 1), call[:kwargs][:from].to_date
        assert_equal Date.new(2026, 10, 31), call[:kwargs][:to].to_date
      end

      test "the page names the range it read" do
        get LABS, params: { from: "2026-10-01", to: "2026-10-31" }

        assert_response :ok
        assert_includes response.body, "2026-10-01"
        assert_includes response.body, "2026-10-31"
      end

      test "a from that is not an ISO date answers 422 and RPMS is not asked" do
        get LABS, params: { from: "2026-13-40" }

        assert_response :unprocessable_entity
        assert_includes response.body, "2026-13-40"
        assert_empty lab_calls
      end

      test "a to in another date format answers 422 and RPMS is not asked" do
        get LABS, params: { from: "2026-10-01", to: "12/01/2026" }

        assert_response :unprocessable_entity
        assert_includes response.body, "12/01/2026"
        assert_empty lab_calls
      end

      test "a from after the to answers 422 and RPMS is not asked" do
        get LABS, params: { from: "2026-11-30", to: "2026-11-01" }

        assert_response :unprocessable_entity
        assert_includes response.body, "2026-11-30"
        assert_includes response.body, "2026-11-01"
        assert_empty lab_calls
      end

      # --- the results ---

      test "released results are listed newest first, each with value, units and reference range" do
        get LABS

        assert_response :ok
        assert_equal [ %w[2026-11-02 GLUCOSE], %w[2026-11-02 CREATININE], %w[2026-10-01 POTASSIUM] ],
                     result_rows.map { |r| [ r["data-specimen-collected"], r["data-test"] ] }

        glucose = row_for("GLUCOSE").text
        %w[182 mg/dL 70-110].each { |part| assert_includes glucose, part }
        potassium = row_for("POTASSIUM").text
        %w[4.1 mmol/L 3.5-5.1].each { |part| assert_includes potassium, part }
      end

      test "an abnormal result carries its flag label, and a normal one carries none" do
        get LABS

        assert_response :ok
        assert_equal "High", row_for("GLUCOSE").at_css("[data-flag]")&.text.to_s.strip
        assert_equal "Critical low", row_for("CREATININE").at_css("[data-flag]")&.text.to_s.strip
        assert_equal "", row_for("POTASSIUM").at_css("[data-flag]")&.text.to_s.strip
      end

      test "a pending specimen is not shown" do
        get LABS

        assert_response :ok
        assert_nil row_for("A1C")
        refute_includes doc.at_css("#lab-results").text, "A1C"
      end

      test "a range with no released specimen says so, naming the range" do
        get LABS, params: { from: "2025-01-01", to: "2025-03-31" }

        assert_response :ok
        none = doc.at_css("#lab-results-none")
        assert none, "expected #lab-results-none"
        assert_includes none.text, "No released lab results were found"
        assert_includes none.text, "2025-01-01"
        assert_includes none.text, "2025-03-31"
        assert_nil doc.at_css("#lab-results")
      end

      test "a range holding only a pending specimen says no released results were found" do
        get LABS, params: { from: "2026-11-15", to: "2026-11-30" }

        assert_response :ok
        assert doc.at_css("#lab-results-none"), "expected #lab-results-none"
        refute_includes response.body, "A1C"
      end

      # --- fail closed ---

      test "a broker failure says the results could not be loaded, never that there are none" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, DFN) { |*, **| raise ::RpmsRpc::Client::RpcError, "ORWLRR INTERIMG failed" }

        get LABS

        assert_equal 1, lab_calls.size, "RPMS was asked"
        unavailable = doc.at_css("#lab-results-unavailable")
        assert unavailable, "expected #lab-results-unavailable"
        assert_includes unavailable.text, "Lab results could not be loaded."
        refute_includes response.body, "No released lab results"
        assert_nil doc.at_css("#lab-results")
        assert_nil doc.at_css("#lab-results-none")
        refute_includes response.body, "ORWLRR INTERIMG failed", "the broker's message is not shown"
      end

      test "a refusal says the user may not view lab results here" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, DFN) { |*, **| raise ::RpmsRpc::Client::RpcRefusedError, "refused" }

        get LABS

        unavailable = doc.at_css("#lab-results-unavailable")
        assert unavailable, "expected #lab-results-unavailable"
        assert_includes unavailable.text, "You are not permitted to view lab results on this RPMS server."
        refute_includes response.body, "No released lab results"
        assert_nil doc.at_css("#lab-results")
      end

      test "an RPC the server does not offer says lab results are not offered" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, DFN) { |*, **| raise ::RpmsRpc::Client::RpcNotAvailableError, "not offered" }

        get LABS

        unavailable = doc.at_css("#lab-results-unavailable")
        assert unavailable, "expected #lab-results-unavailable"
        assert_includes unavailable.text, "Lab results are not offered on this RPMS server."
        refute_includes response.body, "No released lab results"
      end

      test "an error RpmsReadFailure passes through is not rendered as the read's failure" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, DFN) { |*, **| raise ::RpmsRpc::NotConfiguredError, "no identity" }

        begin
          get LABS
        rescue ::RpmsRpc::NotConfiguredError
          nil
        end

        assert_equal 1, lab_calls.size, "RPMS was asked"
        if response
          refute_includes response.body, "Lab results could not be loaded."
          assert_nil doc.at_css("#lab-results-unavailable")
        end
      end

      # --- who may read ---

      test "a token without Observation read is forbidden and RPMS is not asked" do
        teardown_oauth!
        sign_in_clinician!(scopes: "user/Patient.read user/AllergyIntolerance.read user/Condition.read")
        open_patient_context!(DFN)

        get LABS

        assert_response :forbidden
        assert_empty lab_calls
      end

      test "a patient-scoped token bound to another patient cannot read this one's lab results" do
        other = clinician_token(scopes: "patient/Observation.read", app_name: "smart-patient-app", duz: OTHER_DFN)

        get LABS, headers: bearer_headers(other)

        assert_response :forbidden
        assert_equal "Forbidden: Patient context mismatch", response.body
        assert_empty lab_calls
      end

      test "a dfn that is not digits is not routed" do
        get "#{MOUNT}/patients/3x/labs"

        assert_response :not_found
        assert_empty lab_calls
      end

      # --- audit ---

      test "opening lab results is audited against the patient and the acting provider" do
        AuditEvent.delete_all

        get LABS

        assert_response :ok
        event = AuditEvent.where(entity_type: "Patient", entity_identifier: DFN).recent.first
        assert event, "expected an AuditEvent for Patient/#{DFN}"
        assert_equal "R", event.action
        assert_equal "0", event.outcome
        assert_equal DUZ, event.agent_who_identifier, "the acting DUZ must be on the audit row"
      end

      # --- the chart ---

      test "the chart links to the patient's lab results" do
        get "#{MOUNT}/patients/#{DFN}"

        assert_response :ok
        assert_select "a[href=?]", LABS, text: "Lab results"
      end
    end
  end
end
