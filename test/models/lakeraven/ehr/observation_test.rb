# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ObservationTest < ActiveSupport::TestCase
      test "has observation attributes" do
        obs = Observation.new(
          ien: "1", patient_dfn: "100", code: "8480-6",
          display: "Systolic blood pressure", value: "120",
          value_quantity: "120", unit: "mmHg",
          category: "vital-signs", status: "final"
        )
        assert_equal "8480-6", obs.code
        assert_equal "120", obs.value
        assert_equal "mmHg", obs.unit
      end

      test "vital_sign? for vital-signs category" do
        assert Observation.new(category: "vital-signs").vital_sign?
      end

      test "vital_sign? false for laboratory" do
        refute Observation.new(category: "laboratory").vital_sign?
      end

      test "laboratory? for laboratory category" do
        assert Observation.new(category: "laboratory").laboratory?
      end

      test "laboratory? false for vital-signs" do
        refute Observation.new(category: "vital-signs").laboratory?
      end

      test "stores effective_datetime" do
        dt = DateTime.new(2024, 3, 15, 14, 30)
        obs = Observation.new(effective_datetime: dt)
        assert_equal dt, obs.effective_datetime
      end

      test "for_patient returns array" do
        results = Observation.for_patient(1)
        assert_kind_of Array, results
      end

      # -- Gateway DI ----------------------------------------------------------

      test "gateway is configurable" do
        assert Observation.respond_to?(:gateway)
        assert Observation.respond_to?(:gateway=)
      end

      test "gateway defaults to ObservationGateway" do
        assert_equal ObservationGateway, Observation.gateway
      end

      test "for_patient delegates to gateway" do
        mock_gw = Object.new
        def mock_gw.for_patient(_dfn)
          [ Lakeraven::EHR::Observation.new(ien: "99", display: "MOCK BP") ]
        end

        original = Observation.gateway
        begin
          Observation.gateway = mock_gw
          results = Observation.for_patient(1)
          assert_equal 1, results.length
          assert_equal "MOCK BP", results.first.display
        ensure
          Observation.gateway = original
        end
      end

      test "to_fhir returns Observation resource" do
        obs = Observation.new(ien: "42", patient_dfn: "100", status: "final")
        fhir = obs.to_fhir
        assert_equal "Observation", fhir[:resourceType]
        assert_equal "42", fhir[:id]
        assert_equal "final", fhir[:status]
      end

      test "to_fhir includes subject reference" do
        obs = Observation.new(ien: "1", patient_dfn: "100")
        fhir = obs.to_fhir
        assert_equal "Patient/100", fhir.dig(:subject, :reference)
      end

      test "to_fhir includes code" do
        obs = Observation.new(ien: "1", code: "8480-6", display: "Systolic BP")
        fhir = obs.to_fhir
        assert_equal "8480-6", fhir.dig(:code, :coding, 0, :code)
        assert_equal "Systolic BP", fhir.dig(:code, :text)
      end

      test "to_fhir includes valueQuantity with a numeric value" do
        obs = Observation.new(ien: "1", value_quantity: "120", unit: "mmHg")
        fhir = obs.to_fhir
        # Quantity.value is a FHIR decimal — must be a JSON number, not a string.
        assert_equal 120.0, fhir.dig(:valueQuantity, :value)
        assert_equal "mmHg", fhir.dig(:valueQuantity, :unit)
      end

      test "to_fhir omits valueQuantity when the value is not numeric" do
        obs = Observation.new(ien: "1", value_quantity: "n/a", unit: "mmHg")
        assert_nil obs.to_fhir[:valueQuantity]
      end

      test "to_fhir includes category" do
        obs = Observation.new(ien: "1", category: "vital-signs")
        fhir = obs.to_fhir
        assert fhir[:category]&.any?
      end

      # -- SDOH constants --------------------------------------------------------

      test "defines SDOH_CODES constant" do
        assert_equal "71802-3", Observation::SDOH_CODES[:housing_status]
        assert_equal "88122-7", Observation::SDOH_CODES[:food_insecurity]
        assert_equal "93025-5", Observation::SDOH_CODES[:prapare]
        assert_equal "96777-8", Observation::SDOH_CODES[:ahc_hrsn]
        assert_equal "76513-1", Observation::SDOH_CODES[:financial_strain]
        assert_equal "67875-5", Observation::SDOH_CODES[:employment_status]
      end

      test "defines SOGI_CODES constant" do
        assert_equal "76690-7", Observation::SOGI_CODES[:sexual_orientation]
        assert_equal "76691-5", Observation::SOGI_CODES[:gender_identity]
      end

      test "sdoh? for social-history category" do
        assert Observation.new(category: "social-history").sdoh?
      end

      test "sdoh? for survey category" do
        assert Observation.new(category: "survey").sdoh?
      end

      test "sdoh? false for vital-signs" do
        refute Observation.new(category: "vital-signs").sdoh?
      end

      # -- SDOH FHIR serialization -----------------------------------------------

      test "social-history observation to_fhir includes category coding with system" do
        obs = Observation.new(
          ien: "sdoh-1", patient_dfn: "1", category: "social-history",
          code: "71802-3", display: "Housing status", value: "Permanently housed", status: "final"
        )
        fhir = obs.to_fhir
        coding = fhir[:category].first[:coding].first
        assert_equal "http://terminology.hl7.org/CodeSystem/observation-category", coding[:system]
        assert_equal "social-history", coding[:code]
      end

      test "sdoh observation to_fhir includes LOINC code system" do
        obs = Observation.new(
          ien: "sdoh-1", patient_dfn: "1", category: "social-history",
          code: "71802-3", display: "Housing status", status: "final"
        )
        fhir = obs.to_fhir
        assert_equal "http://loinc.org", fhir.dig(:code, :coding, 0, :system)
      end

      test "sdoh observation to_fhir includes valueString" do
        obs = Observation.new(
          ien: "sdoh-1", patient_dfn: "1", category: "social-history",
          code: "71802-3", display: "Housing status",
          value: "Permanently housed", status: "final"
        )
        fhir = obs.to_fhir
        assert_equal "Permanently housed", fhir[:valueString]
      end

      # -- Vital signs -----------------------------------------------------------

      test "defines VITAL_SIGNS_CODES constant" do
        assert Observation::VITAL_SIGNS_CODES[:blood_pressure].present?
        assert Observation::VITAL_SIGNS_CODES[:heart_rate].present?
        assert Observation::VITAL_SIGNS_CODES[:temperature].present?
        assert Observation::VITAL_SIGNS_CODES[:systolic].present?
        assert Observation::VITAL_SIGNS_CODES[:diastolic].present?
      end

      test "blood pressure to_fhir uses component pattern" do
        bp = Observation.new(
          ien: "bp-1", patient_dfn: "1", category: "vital-signs",
          code: Observation::VITAL_SIGNS_CODES[:blood_pressure],
          display: "Blood Pressure", value: "120/80", status: "final"
        )
        fhir = bp.to_fhir
        assert fhir[:component].present?, "Blood pressure should use component pattern"
        assert_nil fhir[:valueQuantity], "Blood pressure should not have flat valueQuantity"
      end

      test "blood pressure components have systolic and diastolic codes" do
        bp = Observation.new(
          ien: "bp-1", patient_dfn: "1", category: "vital-signs",
          code: Observation::VITAL_SIGNS_CODES[:blood_pressure],
          display: "Blood Pressure", value: "120/80", status: "final"
        )
        fhir = bp.to_fhir
        codes = fhir[:component].map { |c| c.dig(:code, :coding, 0, :code) }
        assert_includes codes, Observation::VITAL_SIGNS_CODES[:systolic]
        assert_includes codes, Observation::VITAL_SIGNS_CODES[:diastolic]
      end

      test "blood pressure components have mm[Hg] unit" do
        bp = Observation.new(
          ien: "bp-1", patient_dfn: "1", category: "vital-signs",
          code: Observation::VITAL_SIGNS_CODES[:blood_pressure],
          display: "Blood Pressure", value: "120/80", status: "final"
        )
        fhir = bp.to_fhir
        fhir[:component].each do |component|
          assert_equal "mm[Hg]", component[:valueQuantity][:unit]
          assert_equal "http://unitsofmeasure.org", component[:valueQuantity][:system]
        end
      end

      test "heart rate to_fhir has /min unit" do
        hr = Observation.new(
          ien: "hr-1", patient_dfn: "1", category: "vital-signs",
          code: Observation::VITAL_SIGNS_CODES[:heart_rate],
          display: "Heart Rate", value: "72", value_quantity: "72",
          unit: "/min", status: "final"
        )
        fhir = hr.to_fhir
        assert_equal "/min", fhir[:valueQuantity][:unit]
      end

      test "vital-signs category coding includes system" do
        hr = Observation.new(
          ien: "hr-1", patient_dfn: "1", category: "vital-signs",
          code: Observation::VITAL_SIGNS_CODES[:heart_rate],
          display: "Heart Rate", value: "72", value_quantity: "72",
          unit: "/min", status: "final"
        )
        fhir = hr.to_fhir
        coding = fhir[:category].first[:coding].first
        assert_equal "http://terminology.hl7.org/CodeSystem/observation-category", coding[:system]
        assert_equal "vital-signs", coding[:code]
      end

      test "a vital emits a UCUM code only when it agrees with the recorded unit" do
        hashes = [
          { type: "T", value: "98.6", units: "Celsius", recorded_date: DateTime.now },
          { type: "T", value: "98.6", units: "", recorded_date: DateTime.now },
          { type: "T", value: "98.6", units: "[degF]", recorded_date: DateTime.now },
          { type: "PAIN", value: "4", units: "", recorded_date: DateTime.now }
        ]
        obs = Observation.from_vital_hashes(hashes, patient_dfn: "1")

        temps = obs.select { |o| o.code == Observation::VITAL_SIGNS_CODES[:temperature] }

        # 1. Recorded unit is text not equal to map's UCUM unit
        temp_diff = temps.find { |o| o.unit == "Celsius" }.to_fhir
        assert_equal "Celsius", temp_diff[:valueQuantity][:unit]
        assert_nil temp_diff[:valueQuantity][:code]
        assert_nil temp_diff[:valueQuantity][:system]

        # 2. Recorded unit blank -> map unit, code, system (temps keep input order)
        temp_blank = temps[1].to_fhir
        assert_equal "[degF]", temp_blank[:valueQuantity][:unit]
        assert_equal "[degF]", temp_blank[:valueQuantity][:code]
        assert_equal "http://unitsofmeasure.org", temp_blank[:valueQuantity][:system]

        # 3. Recorded unit equal to the map unit
        temp_same = temps[2].to_fhir
        assert_equal "[degF]", temp_same[:valueQuantity][:unit]
        assert_equal "[degF]", temp_same[:valueQuantity][:code]
        assert_equal "http://unitsofmeasure.org", temp_same[:valueQuantity][:system]

        # 4. Keep the PAIN/blank case
        pain = obs.find { |o| o.display == "PAIN" }
        pain_fhir = pain.to_fhir
        assert_nil pain_fhir[:valueQuantity][:unit]
        assert_nil pain_fhir[:valueQuantity][:code]
        assert_nil pain_fhir[:valueQuantity][:system]
      end

      # #1027: US Core 6.1.0 profiles for the measurement types RPMS stores.
      US_CORE = "http://hl7.org/fhir/us/core/StructureDefinition"
      UCUM = "http://unitsofmeasure.org"
      WHEN_1027 = Time.new(2026, 10, 5, 9, 30)

      def fhir_for(type, value, units)
        row = { measurement_ien: 430, type: type, value: value, units: units, recorded_date: WHEN_1027 }
        Observation.from_vital_hashes([ row ], patient_dfn: "1").first.to_fhir
      end

      {
        "HC"   => [ "9843-4",  "us-core-head-circumference" ],
        "BMIP" => [ "59576-9", "us-core-pediatric-bmi-for-age" ],
        "WLP"  => [ "77606-2", "us-core-pediatric-weight-for-height" ],
        "HCP"  => [ "8289-1",  "us-core-head-occipital-frontal-circumference-percentile" ]
      }.each do |type, (loinc, profile)|
        test "#{type} maps to LOINC #{loinc}, vital-signs, profile #{profile}" do
          units = type == "HC" ? "in" : "%"
          fhir = fhir_for(type, "16.5", units)

          assert_includes fhir.dig(:code, :coding).to_a.map { |c| [ c[:system], c[:code] ] }, [ "http://loinc.org", loinc ]
          assert_includes fhir.dig(:meta, :profile), "#{US_CORE}/#{profile}"
          assert_equal "vital-signs", fhir.dig(:category, 0, :coding, 0, :code)
        end
      end

      test "HC serves the recorded value unchanged with UCUM [in_i] for inches and cm for cm" do
        inches = fhir_for("HC", "16.5", "in")[:valueQuantity]
        assert_equal 16.5, inches[:value].to_f
        assert_equal UCUM, inches[:system]
        assert_equal "[in_i]", inches[:code]
        assert_equal "cm", fhir_for("HC", "41.9", "cm")[:valueQuantity][:code]
      end

      test "BP recorded in inches gets no [in_i] code on its components" do
        bp = fhir_for("BP", "120/80", "in")
        codes = bp[:component].map { |c| c.dig(:valueQuantity, :code) }
        assert_not_includes codes, "[in_i]"
      end

      test "BMI recorded in kg gets no kg code (different dimension)" do
        assert_not_equal "kg", fhir_for("BMI", "17.2", "kg")[:valueQuantity][:code]
      end

      test "a recorded unit of the same dimension as the mapped unit gets its UCUM code" do
        assert_equal "kg", fhir_for("WT", "70", "kg")[:valueQuantity][:code]
        assert_equal "cm", fhir_for("HT", "170", "cm")[:valueQuantity][:code]
        assert_equal "[in_i]", fhir_for("HC", "16.5", "in")[:valueQuantity][:code]
      end

      test "percentile types serve the stored value with UCUM %" do
        { "BMIP" => "55", "WLP" => "48", "HCP" => "60" }.each do |type, stored|
          quantity = fhir_for(type, stored, "%")[:valueQuantity]
          assert_equal stored.to_f, quantity[:value].to_f, type
          assert_equal "%", quantity[:code], type
          assert_equal UCUM, quantity[:system], type
        end
      end

      %w[O2 POX].each do |type|
        test "#{type} pulse oximetry carries LOINC 2708-6 and 59408-5, its profile and code %" do
          fhir = fhir_for(type, "98", nil)

          codes = fhir[:code][:coding].select { |c| c[:system] == "http://loinc.org" }.map { |c| c[:code] }
          assert_includes codes, "2708-6"
          assert_includes codes, "59408-5"
          assert_includes fhir.dig(:meta, :profile), "#{US_CORE}/us-core-pulse-oximetry"
          assert_equal "%", fhir[:valueQuantity][:code]
        end
      end
    end
  end
end
