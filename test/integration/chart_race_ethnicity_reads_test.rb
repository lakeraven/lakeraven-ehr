# frozen_string_literal: true

require "test_helper"
require_relative "../support/patient_banner_test_helper"
require_relative "../support/url_patient_context_test_helper"

module Lakeraven
  module EHR
    # HTML chart render_html_chart builds fhir_bundle (Patient#to_fhir reads
    # race/ethnicity) even though the page does not display it; FHIR egress must
    # keep the read (#1188).
    class ChartRaceEthnicityReadsTest < ActionDispatch::IntegrationTest
      include PatientBannerTestHelper
      include UrlPatientContextTestHelper
      include SmartAuthTestHelper

      RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"
      PATIENT_DFN = 1

      setup do
        @demo_original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
      end

      teardown do
        RpmsRpc.configure { |c| c.client = @demo_original_client } if @demo_original_client
        @demo_original_client = nil
        teardown_smart_auth if @headers
        @headers = nil
      end

      test "HTML chart render does not call PatientProfileGateway race_ethnicity" do
        gateway_calls = []
        restore = install_race_ethnicity_recorder(gateway_calls)

        sign_in_clinician!
        get_chart_for_dfn!(PATIENT_DFN)

        assert_response :success
        assert_equal "text/html", response.media_type
        assert_includes response.body, %(id="chart-problems")
        assert_empty gateway_calls,
                     "HTML chart must not read race_ethnicity for bundle assembly (got #{gateway_calls.inspect})"
      ensure
        restore&.call
      end

      test "chart FHIR egress reads race_ethnicity once and carries us-core-race on the Patient" do
        gateway_calls = []
        restore = install_race_ethnicity_recorder(gateway_calls)
        setup_smart_auth(scopes: "system/*.read")

        get "/patients/#{PATIENT_DFN}.json", headers: @headers

        assert_response :ok
        assert_equal "application/fhir+json", response.media_type
        bundle = JSON.parse(response.body)
        assert_equal "Bundle", bundle["resourceType"]

        patient = bundle["entry"]
          &.map { |entry| entry["resource"] }
          &.find { |resource| resource["resourceType"] == "Patient" }
        refute_nil patient, "Bundle should contain a Patient"

        assert_race_extension_from_stub(patient)
        assert_equal [ PATIENT_DFN ], gateway_calls,
                     "FHIR chart egress must read race_ethnicity once for the patient (got #{gateway_calls.inspect})"
      ensure
        restore&.call
      end

      private

      def install_race_ethnicity_recorder(gateway_calls)
        on_file = {
          races: [
            {
              ien: 1,
              name: "AMERICAN INDIAN OR ALASKA NATIVE",
              method: 1,
              method_name: "SELF IDENTIFICATION",
              hl7_value: "1002-5"
            }
          ],
          ethnicities: []
        }
        StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
          gateway_calls << dfn.to_i
          on_file
        end
      end

      def assert_race_extension_from_stub(resource)
        race_ext = (resource["extension"] || []).find { |extension| extension["url"] == RACE_URL }
        refute_nil race_ext, "race extension present"
        omb = (race_ext["extension"] || []).select { |extension| extension["url"] == "ombCategory" }
        codes = omb.map { |extension| extension.dig("valueCoding", "code") }
        assert_includes codes, "1002-5", "Patient carries on-file OMB race code"
      end
    end
  end
end
