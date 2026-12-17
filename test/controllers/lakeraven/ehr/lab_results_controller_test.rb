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

      # --- the Part 2 egress seam ---
      #
      # Lab results can carry 42 CFR Part 2 content (a drug screen), so the
      # page is wired through filter_fhir_for_egress as the screenings pages
      # are: the released results go to the filter as Observations in one
      # searchset Bundle, and the page shows only what comes back.

      # Replaces Part2EgressFilter.call with `implementation` for the block,
      # the way FhirReadEgressTest#stub_egress_filter does, restoring it in
      # ensure; `handed` collects each payload the filter was given.
      def with_egress_filter(implementation, handed = [])
        filter = Part2EgressFilter.singleton_class
        original = filter.instance_method(:call)
        filter.define_method(:call) do |payload, *_rest, **_opts|
          handed << payload
          implementation.call(payload)
        end
        yield
      ensure
        filter.define_method(:call, original)
      end

      def bundle_observations(bundle)
        Array(bundle["entry"]).map { |e| e["resource"] }.select { |r| r.is_a?(Hash) && r["resourceType"] == "Observation" }
      end

      # The page's lab payload: a Bundle with Observations in it. Anything
      # else the page sends through the seam (the patient banner) is passed
      # through untouched by the stubs below, so each test is about labs.
      def lab_bundle?(payload)
        return false unless payload.is_a?(Hash)

        bundle = payload.deep_stringify_keys
        bundle["resourceType"] == "Bundle" && bundle_observations(bundle).any?
      end

      def on_lab_bundle(implementation)
        ->(payload) { lab_bundle?(payload) ? implementation.call(payload) : payload }
      end

      # The payload with the Observations whose code text is one of `names`
      # taken out.
      def dropping(payload, *names)
        return payload unless lab_bundle?(payload)

        bundle = payload.deep_dup.deep_stringify_keys
        bundle["entry"] = Array(bundle["entry"]).reject { |e| names.include?(e.dig("resource", "code", "text")) }
        bundle["total"] = bundle["entry"].size if bundle.key?("total")
        bundle
      end

      test "the filter is handed a searchset Bundle with an Observation for each released result and none for the pending one" do
        handed = []
        with_egress_filter(->(payload) { payload }, handed) { get LABS }

        assert_response :ok
        bundles = handed.select { |p| p.is_a?(Hash) }.map(&:deep_stringify_keys).select { |p| p["resourceType"] == "Bundle" }
        lab_bundles = bundles.select { |b| bundle_observations(b).any? }
        assert_equal 1, lab_bundles.size, "one Bundle holds the page's results"
        bundle = lab_bundles.first
        assert_equal "searchset", bundle["type"]

        observations = bundle_observations(bundle)
        names = observations.map { |o| o.dig("code", "text") }
        assert_equal %w[CREATININE GLUCOSE POTASSIUM], names.sort
        refute_includes names, "A1C"
        assert observations.all? { |o| o.dig("subject", "reference") == "Patient/#{DFN}" }
        assert_equal observations.size, observations.map { |o| o["id"] }.compact.uniq.size, "each Observation has its own id"
      end

      test "a filter that refuses answers 503 and shows no lab value" do
        with_egress_filter(on_lab_bundle(->(_payload) { nil })) { get LABS }

        assert_response :service_unavailable
        %w[182 4.1 70-110 3.5-5.1 GLUCOSE POTASSIUM CREATININE].each do |value|
          refute_includes response.body, value, "a refused page carries no lab value (#{value})"
        end
        refute_includes response.body, "No released lab results"
      end

      test "a result the filter drops is not shown, and the others are" do
        with_egress_filter(->(payload) { dropping(payload, "GLUCOSE") }) { get LABS }

        assert_response :ok
        assert_nil row_for("GLUCOSE"), "the filter dropped GLUCOSE"
        results = doc.at_css("#lab-results")
        assert results, "expected #lab-results"
        refute_includes results.text, "GLUCOSE"
        refute_includes results.text, "182"
        assert row_for("POTASSIUM"), "POTASSIUM came back from the filter"
        %w[4.1 mmol/L 3.5-5.1].each { |part| assert_includes row_for("POTASSIUM").text, part }
        assert row_for("CREATININE"), "CREATININE came back from the filter"
        assert_equal "Critical low", row_for("CREATININE").at_css("[data-flag]")&.text.to_s.strip
      end

      test "a row is rendered from the Observation the filter returned, not from the RPMS read" do
        rewrite = lambda do |payload|
          bundle = payload.deep_dup.deep_stringify_keys
          glucose = bundle_observations(bundle).find { |o| o.dig("code", "text") == "GLUCOSE" }
          glucose["valueQuantity"] = { "value" => 99, "unit" => "mg/dL" } if glucose
          glucose&.delete("valueString")
          glucose&.delete("interpretation")
          bundle
        end

        with_egress_filter(on_lab_bundle(rewrite)) { get LABS }

        assert_response :ok
        glucose = row_for("GLUCOSE")
        assert glucose, "GLUCOSE came back from the filter"
        assert_includes glucose.text, "99"
        refute_includes glucose.text, "182", "the value RPMS gave is not what the filter returned"
        assert_equal "", glucose.at_css("[data-flag]")&.text.to_s.strip, "the filter took the interpretation out"
      end

      test "when the filter drops every result the page says they could not be shown, never that there are none" do
        with_egress_filter(->(payload) { dropping(payload, "GLUCOSE", "CREATININE", "POTASSIUM") }) { get LABS }

        assert_response :ok
        assert doc.at_css("#lab-results-withheld"), "expected #lab-results-withheld"
        assert_nil doc.at_css("#lab-results-none")
        refute_includes response.body, "No released lab results"
        %w[GLUCOSE POTASSIUM CREATININE 182].each { |value| refute_includes response.body, value }
      end

      test "an empty Bundle back from the filter is withheld, not none" do
        with_egress_filter(on_lab_bundle(->(_payload) { { "resourceType" => "Bundle", "type" => "searchset", "entry" => [] } })) { get LABS }

        assert_response :ok
        assert doc.at_css("#lab-results-withheld"), "expected #lab-results-withheld"
        refute_includes response.body, "No released lab results"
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
      # --- the patient's dfn (#1337 review) ---

      test "a non-canonical dfn reads the patient it names, not a false no results" do
        open_patient_context!("01")
        RpmsStandIn.answer(RpmsRpc::Lab, :results, "1") do |_dfn, from:, to: Date.today|
          SPECIMENS.select { |s| s[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
        end

        get "#{MOUNT}/patients/01/labs"

        assert_response :ok
        assert_equal [ "1" ], lab_calls.map { |c| c[:args].first.to_s }
        assert_nil doc.at_css("#lab-results-none")
        assert row_for("GLUCOSE"), "patient 1's results are listed"
      end

      # The session binds the patient as typed ("01"), and the patient
      # context guard compares the raw route dfn to it. A link or form
      # built from the canonical dfn ("1") then leads to a 403. The page's
      # own links must keep the dfn the context was opened with, while RPMS
      # and the audit row still see the canonical one.

      def open_zero_padded_context!
        open_patient_context!("01")
        RpmsStandIn.answer(RpmsRpc::Lab, :results, "1") do |_dfn, from:, to: Date.today|
          SPECIMENS.select { |s| s[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
        end
      end

      test "with context opened as 01, the range form posts back to /patients/01/labs and following it answers 200" do
        open_zero_padded_context!

        get "#{MOUNT}/patients/01/labs"

        assert_response :ok
        form = doc.at_css("form#lab-results-range")
        assert form, "the range form is rendered"
        assert_equal "#{MOUNT}/patients/01/labs", form["action"],
                     "the range form leaves the patient context the session opened"

        get form["action"], params: { from: "2026-10-01", to: "2026-10-31" }

        assert_response :ok
        assert_equal [ "1", "1" ], lab_calls.map { |c| c[:args].first.to_s }
      end

      test "with context opened as 01, the chart links lab results to /patients/01/labs and following it answers 200" do
        open_zero_padded_context!

        get "#{MOUNT}/patients/01"

        assert_response :ok
        link = doc.css("a").find { |a| a.text.strip == "Lab results" }
        assert link, "the chart links to lab results"
        assert_equal "#{MOUNT}/patients/01/labs", link["href"],
                     "the chart's lab link leaves the patient context the session opened"

        get link["href"]

        assert_response :ok
        assert_equal [ "1" ], lab_calls.map { |c| c[:args].first.to_s }
      end

      test "with context opened as 01, RPMS is asked for 1 and the Patient audit row names 1" do
        open_zero_padded_context!
        AuditEvent.delete_all

        get "#{MOUNT}/patients/01/labs"

        assert_response :ok
        assert_equal [ "1" ], lab_calls.map { |c| c[:args].first.to_s }
        assert AuditEvent.where(entity_type: "Patient", entity_identifier: "1").exists?,
               "the Patient audit row names the canonical dfn"
        refute AuditEvent.where(entity_type: "Patient", entity_identifier: "01").exists?,
               "no Patient audit row names the dfn as typed"
      end

      [ "0", "000" ].each do |dfn|
        test "a dfn that names no patient (#{dfn}) is not found and RPMS is not asked" do
          get "#{MOUNT}/patients/#{dfn}/labs"

          assert_response :not_found
          assert_empty lab_calls
          refute_includes response.body, "No released lab results"
        end
      end

      # --- the value as RPMS recorded it (#1337 review) ---

      def answer_tests(*tests)
        answer_results([ self.class.specimen(collected: [ 2026, 11, 2 ], released: [ 2026, 11, 2 ], tests: tests) ])
      end

      def value_cells(test_name) = row_for(test_name).css("td").map { |td| td.text.strip }

      test "a value is shown as RPMS recorded it, with its units" do
        answer_tests(
          { test_ien: 173, name: "CREATININE", value: "1.50", flag: nil, units: "mg/dL", range: "0.6-1.3", loinc: nil },
          { test_ien: 300, name: "TROPONIN", value: "0.00001", flag: nil, units: "ng/mL", range: nil, loinc: nil },
          { test_ien: 301, name: "TRIGLYCERIDE", value: ">500", flag: "H", units: "mg/dL", range: "<150", loinc: nil },
          { test_ien: 302, name: "HCG", value: "POS", flag: nil, units: "mIU/mL", range: "NEG", loinc: nil }
        )

        get LABS

        assert_response :ok
        { "CREATININE" => %w[1.50 mg/dL], "TROPONIN" => %w[0.00001 ng/mL],
          "TRIGLYCERIDE" => %w[>500 mg/dL], "HCG" => %w[POS mIU/mL] }.each do |name, (value, units)|
          cells = value_cells(name)
          assert_includes cells, value, "#{name} shows #{value}: #{cells.inspect}"
          assert_includes cells, units, "#{name} shows #{units}: #{cells.inspect}"
        end
        refute_includes response.body, "1.0e-05"
      end

      test "a quantity the filter returns without its text is shown without an exponent" do
        rewrite = lambda do |payload|
          bundle = payload.deep_dup.deep_stringify_keys
          glucose = bundle_observations(bundle).find { |o| o.dig("code", "text") == "GLUCOSE" }
          glucose["valueQuantity"] = { "value" => 0.00001, "unit" => "mg/dL" } if glucose
          bundle
        end

        with_egress_filter(on_lab_bundle(rewrite)) { get LABS }

        assert_response :ok
        assert_includes value_cells("GLUCOSE"), "0.00001"
        refute_includes response.body, "1.0e-05"
      end

      test "a value the filter rewrote is shown as filtered, not as the text RPMS recorded" do
        rewrite = lambda do |payload|
          bundle = payload.deep_dup.deep_stringify_keys
          glucose = bundle_observations(bundle).find { |o| o.dig("code", "text") == "GLUCOSE" }
          glucose["valueQuantity"]["value"] = 99 if glucose
          bundle
        end

        with_egress_filter(on_lab_bundle(rewrite)) { get LABS }

        assert_response :ok
        cells = value_cells("GLUCOSE")
        assert_includes cells, "99", "the filtered value: #{cells.inspect}"
        refute_includes row_for("GLUCOSE").text, "182", "the stale rendered text is not shown"
      end

      # --- no result silently lost (#1337 review) ---

      test "two specimens with no accession collected the same minute are both shown" do
        serum = self.class.specimen(collected: [ 2026, 11, 2 ], released: [ 2026, 11, 2 ], tests: [ GLUCOSE ]).merge(accession: nil)
        urine = self.class.specimen(collected: [ 2026, 11, 2 ], released: [ 2026, 11, 2 ], tests: [ GLUCOSE.merge(value: "15") ])
                          .merge(accession: nil, specimen_ien: 71, specimen: "URINE")
        answer_results([ serum, urine ])

        get LABS

        assert_response :ok
        rows = result_rows
        assert_equal 2, rows.size, "both results are shown"
        assert_includes rows.map(&:text).join, "SERUM"
        assert_includes rows.map(&:text).join, "URINE"
        assert_nil doc.at_css("#lab-results-partial")
      end

      test "a filter that drops one of three results says some could not be shown and lists the others" do
        with_egress_filter(->(payload) { dropping(payload, "CREATININE") }) { get LABS }

        assert_response :ok
        partial = doc.at_css("#lab-results-partial")
        assert partial, "expected #lab-results-partial"
        assert_includes partial.text, "could not be shown"
        refute_match(/\d/, partial.text.gsub(/\d{4}-\d{2}-\d{2}/, ""), "no count")
        assert row_for("GLUCOSE")
        assert row_for("POTASSIUM")
        assert_nil row_for("CREATININE")
        assert_nil doc.at_css("#lab-results-withheld")
      end

      test "an Observation the page cannot read is counted as not shown" do
        rewrite = lambda do |payload|
          bundle = payload.deep_dup.deep_stringify_keys
          glucose = bundle_observations(bundle).find { |o| o.dig("code", "text") == "GLUCOSE" }
          glucose["effectiveDateTime"] = "not a date" if glucose
          bundle
        end

        with_egress_filter(on_lab_bundle(rewrite)) { get LABS }

        assert_response :ok
        assert doc.at_css("#lab-results-partial"), "expected #lab-results-partial"
        assert_nil row_for("GLUCOSE")
        assert row_for("POTASSIUM")
      end

      test "a page showing every result it sent has no partial notice" do
        get LABS

        assert_response :ok
        assert_nil doc.at_css("#lab-results-partial")
      end

      # --- the range is bounded (#1337 review) ---

      test "a to after the site's today answers 422 naming today, and RPMS is not asked" do
        get LABS, params: { from: "2026-11-01", to: "2026-12-02" }

        assert_response :unprocessable_entity
        assert_includes doc.at_css("#lab-results-range-invalid").text, "may not be after today (2026-12-01)"
        assert_empty lab_calls
      end

      test "a far-future to answers 422 and RPMS is not asked" do
        get LABS, params: { from: "2026-11-01", to: "9999-12-31" }

        assert_response :unprocessable_entity
        assert_empty lab_calls
      end

      test "a range over 730 days answers 422 naming the limit, and RPMS is not asked" do
        get LABS, params: { from: "2024-11-30", to: "2026-12-01" }

        assert_response :unprocessable_entity
        assert_includes doc.at_css("#lab-results-range-invalid").text, "730 days"
        assert_empty lab_calls
      end

      test "a from far in the past answers 422 and RPMS is not asked" do
        get LABS, params: { from: "1900-01-01" }

        assert_response :unprocessable_entity
        assert_empty lab_calls
      end

      test "a range of exactly 730 days is read" do
        get LABS, params: { from: "2024-12-01", to: "2026-12-01" }

        assert_response :ok
        assert_equal 1, lab_calls.size
      end

      test "the range is passed to RPMS as Dates" do
        get LABS, params: { from: "2026-10-01", to: "2026-10-31" }

        call = lab_calls.first
        assert call[:kwargs][:from].instance_of?(Date), "from is a #{call[:kwargs][:from].class}"
        assert call[:kwargs][:to].instance_of?(Date), "to is a #{call[:kwargs][:to].class}"
      end

      test "the default range is passed to RPMS as Dates" do
        get LABS

        assert lab_calls.first[:kwargs][:to].instance_of?(Date), "to is a #{lab_calls.first[:kwargs][:to].class}"
      end
    end
  end
end
