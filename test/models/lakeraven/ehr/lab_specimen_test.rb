# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # A released lab specimen as FHIR (#1337): one R4 Observation per result,
    # so the lab page can hand its results to the Part 2 egress seam the way
    # the screenings pages do. What RPMS gave is carried; what it did not
    # give is left out, never invented.
    #
    # Specimens are built the way the page gets them, through
    # LabGateway.released_results, so this test pins no constructor.
    class LabSpecimenTest < ActiveSupport::TestCase
      class FakeLab
        def initialize(answer) = @answer = answer

        def results(_dfn, from:, to:) = @answer
      end

      DFN = "3"
      COLLECTED = Time.new(2026, 11, 2, 8, 0, 0, "-07:00")
      RELEASED = Time.new(2026, 11, 2, 15, 0, 0, "-07:00")
      CATEGORY_SYSTEM = "http://terminology.hl7.org/CodeSystem/observation-category"
      INTERPRETATION_SYSTEM = "http://terminology.hl7.org/CodeSystem/v3-ObservationInterpretation"
      LOINC = "http://loinc.org"

      def lab_test(name:, value: "182", flag: nil, units: "mg/dL", range: "70-110", loinc: "2345-7", ien: 175)
        { test_ien: ien, name: name, value: value, flag: flag, units: units, range: range, loinc: loinc }
      end

      def specimen_row(tests:, collected_at: COLLECTED, released_at: RELEASED, accession: "CH 1102 1")
        { area: "CH", collected_at: collected_at, specimen_ien: 72, specimen: "SERUM", accession: accession,
          provider: "PROVIDER,TEST", tests: tests, text: [], released_at: released_at, status: :final }
      end

      def specimens(*rows)
        LabGateway.released_results(DFN, from: Date.new(2026, 9, 1), to: Date.new(2026, 12, 1), via: FakeLab.new(rows))
      end

      # The Observations for one specimen holding the given tests, with
      # string keys, so the assertions read the same whichever key type the
      # model chose.
      def observations(*tests, **specimen)
        specimens(specimen_row(tests: tests, **specimen)).first.to_fhir_resources(DFN).map(&:deep_stringify_keys)
      end

      def observation(**test) = observations(lab_test(**test)).sole

      test "answers an Array of Hashes, one Observation per result" do
        resources = specimens(specimen_row(tests: [ lab_test(name: "GLUCOSE"), lab_test(name: "POTASSIUM", ien: 177) ]))
                    .first.to_fhir_resources(DFN)

        assert_kind_of Array, resources
        assert_equal 2, resources.size
        assert resources.all?(Hash)
        assert_equal %w[Observation Observation], resources.map { |r| r.deep_stringify_keys["resourceType"] }
      end

      test "each Observation is final, laboratory, about the patient, with its times" do
        obs = observation(name: "GLUCOSE")

        assert_equal "Observation", obs["resourceType"]
        assert_equal "final", obs["status"]
        codings = Array(obs["category"]).flat_map { |c| Array(c["coding"]) }
        assert_includes codings.map { |c| [ c["system"], c["code"] ] }, [ CATEGORY_SYSTEM, "laboratory" ]
        assert_equal({ "reference" => "Patient/#{DFN}" }, obs["subject"])
        assert_equal COLLECTED, Time.iso8601(obs["effectiveDateTime"])
        assert_equal RELEASED, Time.iso8601(obs["issued"])
      end

      test "the code names the test and carries its LOINC" do
        obs = observation(name: "GLUCOSE", loinc: "2345-7")

        assert_equal "GLUCOSE", obs.dig("code", "text")
        assert_equal [ [ LOINC, "2345-7" ] ], Array(obs.dig("code", "coding")).map { |c| [ c["system"], c["code"] ] }
      end

      test "a result with no LOINC has no LOINC coding, and none is invented" do
        obs = observation(name: "COMMENT", value: "SEE NOTE", units: nil, range: nil, loinc: nil)

        assert_equal "COMMENT", obs.dig("code", "text")
        refute Array(obs.dig("code", "coding")).any? { |c| c["system"] == LOINC }, "no LOINC coding without a LOINC"
      end

      test "a whole-number value is a valueQuantity with its units" do
        obs = observation(name: "GLUCOSE", value: "182", units: "mg/dL")

        assert_equal 182, obs.dig("valueQuantity", "value")
        assert_equal "mg/dL", obs.dig("valueQuantity", "unit")
        refute obs.key?("valueString")
      end

      test "a decimal value is a valueQuantity with its units" do
        obs = observation(name: "POTASSIUM", value: "4.1", units: "mmol/L")

        assert_in_delta 4.1, obs.dig("valueQuantity", "value"), 1e-9
        assert_kind_of Numeric, obs.dig("valueQuantity", "value")
        assert_equal "mmol/L", obs.dig("valueQuantity", "unit")
        refute obs.key?("valueString")
      end

      test "a word value is a valueString" do
        obs = observation(name: "UDS OPIATES", value: "POS", units: nil, range: "NEG", loinc: nil)

        assert_equal "POS", obs["valueString"]
        refute obs.key?("valueQuantity")
      end

      test "a comparator value is a valueString, kept as RPMS gave it" do
        obs = observation(name: "TRIGLYCERIDE", value: ">500")

        assert_equal ">500", obs["valueString"]
        refute obs.key?("valueQuantity")
      end

      test "an absent value has no value element" do
        obs = observation(name: "GLUCOSE", value: nil, units: nil)

        refute obs.key?("valueQuantity")
        refute obs.key?("valueString")
      end

      test "the reference range is carried as text" do
        assert_equal [ { "text" => "70-110" } ], observation(name: "GLUCOSE", range: "70-110")["referenceRange"]
      end

      test "an absent reference range has no referenceRange" do
        refute observation(name: "GLUCOSE", range: nil).key?("referenceRange")
      end

      { "H" => "H", "L" => "L", "H*" => "HH", "L*" => "LL" }.each do |flag, code|
        test "flag #{flag} is interpretation #{code}" do
          interpretation = observation(name: "GLUCOSE", flag: flag)["interpretation"]

          codings = Array(interpretation).flat_map { |i| Array(i["coding"]) }
          assert_equal [ [ INTERPRETATION_SYSTEM, code ] ], codings.map { |c| [ c["system"], c["code"] ] }
        end
      end

      test "an unknown flag is interpretation text alone, as RPMS gave it" do
        assert_equal [ { "text" => "A" } ], observation(name: "GLUCOSE", flag: "A")["interpretation"]
      end

      test "no flag has no interpretation" do
        refute observation(name: "GLUCOSE", flag: nil).key?("interpretation")
      end

      test "an empty flag has no interpretation" do
        refute observation(name: "GLUCOSE", flag: "").key?("interpretation")
      end

      test "every Observation on a page has its own id" do
        page = specimens(
          specimen_row(tests: [ lab_test(name: "GLUCOSE"), lab_test(name: "CREATININE", ien: 173) ]),
          specimen_row(tests: [ lab_test(name: "POTASSIUM", ien: 177), lab_test(name: "SODIUM", ien: 176) ],
                       collected_at: Time.new(2026, 10, 1, 8, 0, 0, "-07:00"),
                       released_at: Time.new(2026, 10, 1, 14, 0, 0, "-07:00"), accession: "CH 1001 4")
        )

        ids = page.flat_map { |s| s.to_fhir_resources(DFN).map { |r| r.deep_stringify_keys["id"] } }

        assert_equal 4, ids.size
        assert ids.all? { |id| id.is_a?(String) && !id.empty? }, "every Observation has an id: #{ids.inspect}"
        assert_equal ids.uniq, ids, "ids are unique within the page"
      end

      test "two results of the same test in one specimen still have their own ids" do
        ids = observations(lab_test(name: "GLUCOSE"), lab_test(name: "GLUCOSE")).map { |o| o["id"] }

        assert_equal 2, ids.compact.uniq.size
      end

      test "the same specimen read twice gives the same ids" do
        first = observations(lab_test(name: "GLUCOSE")).map { |o| o["id"] }
        second = observations(lab_test(name: "GLUCOSE")).map { |o| o["id"] }

        assert_equal first, second
      end
      # --- the value as RPMS recorded it (#1337 review) ---

      RENDERED_VALUE = "http://hl7.org/fhir/StructureDefinition/rendered-value"
      UNITS_EXTENSION = "https://lakeraven.dev/fhir/StructureDefinition/lab-result-units"

      def rendered_value(obs)
        Array(obs.dig("valueQuantity", "_value", "extension")).find { |e| e["url"] == RENDERED_VALUE }&.dig("valueString")
      end

      def read_back(**test) = LabResult.from_fhir_observation(observation(**test))

      test "a decimal value carries the exact text RPMS recorded as the rendered-value extension" do
        obs = observation(name: "CREATININE", value: "1.50", units: "mg/dL")

        assert_in_delta 1.5, obs.dig("valueQuantity", "value"), 1e-9
        assert_equal "1.50", rendered_value(obs)
        assert_equal "mg/dL", obs.dig("valueQuantity", "unit")
      end

      test "a very small value is a JSON number and carries its text" do
        obs = observation(name: "TROPONIN", value: "0.00001", units: "ng/mL")

        assert_kind_of Numeric, obs.dig("valueQuantity", "value")
        assert_in_delta 0.00001, obs.dig("valueQuantity", "value"), 1e-12
        assert_equal "0.00001", rendered_value(obs)
      end

      test "a value read back is the text RPMS recorded" do
        assert_equal "1.50", read_back(name: "CREATININE", value: "1.50").value
        assert_equal "0.00001", read_back(name: "TROPONIN", value: "0.00001").value
        assert_equal "182", read_back(name: "GLUCOSE", value: "182").value
      end

      test "a quantity with no rendered text reads back without an exponent" do
        obs = { "resourceType" => "Observation", "code" => { "text" => "TROPONIN" },
                "valueQuantity" => { "value" => 0.00001, "unit" => "ng/mL" } }

        result = LabResult.from_fhir_observation(obs)

        assert_equal "0.00001", result.value
        assert_equal "ng/mL", result.units
      end

      test "a comparator value keeps its units through the round trip" do
        obs = observation(name: "TRIGLYCERIDE", value: ">500", units: "mg/dL")
        result = LabResult.from_fhir_observation(obs)

        assert_equal ">500", result.value
        assert_equal "mg/dL", result.units
      end

      test "a word value keeps the units RPMS gave on the lab-result-units extension" do
        obs = observation(name: "HCG", value: "POS", units: "mIU/mL", loinc: nil)

        assert_equal "POS", obs["valueString"]
        assert_equal [ { "url" => UNITS_EXTENSION, "valueString" => "mIU/mL" } ], obs["extension"]
        result = LabResult.from_fhir_observation(obs)
        assert_equal "POS", result.value
        assert_equal "mIU/mL", result.units
      end

      test "a word value with no units has no units extension" do
        refute observation(name: "UDS OPIATES", value: "NEG", units: nil).key?("extension")
      end

      # --- ids unique by construction (#1337 review) ---

      test "two specimens with no accession collected the same minute have their own ids" do
        serum = specimen_row(tests: [ lab_test(name: "GLUCOSE") ], accession: nil)
        urine = specimen_row(tests: [ lab_test(name: "GLUCOSE") ], accession: nil).merge(specimen_ien: 71, specimen: "URINE")

        ids = specimens(serum, urine).flat_map { |s| s.to_fhir_resources(DFN).map { |r| r.deep_stringify_keys["id"] } }

        assert_equal 2, ids.size
        assert_equal ids.uniq, ids, "ids are unique within the page"
      end

      test "two identical specimen rows in one answer still have their own ids" do
        row = specimen_row(tests: [ lab_test(name: "GLUCOSE") ], accession: nil)

        ids = specimens(row, row.dup).flat_map { |s| s.to_fhir_resources(DFN).map { |r| r.deep_stringify_keys["id"] } }

        assert_equal 2, ids.uniq.size
        assert ids.all? { |id| id.match?(/\A[A-Za-z0-9.-]{1,64}\z/) }, "FHIR ids: #{ids.inspect}"
      end
    end
  end
end
