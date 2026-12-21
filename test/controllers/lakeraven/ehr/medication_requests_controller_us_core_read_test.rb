# frozen_string_literal: true

require "test_helper"
require_relative "../../../dummy/lib/lakeraven_demo_seeds"

module Lakeraven
  module EHR
    class MedicationRequestsControllerUsCoreReadTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      setup do
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
        setup_smart_auth
      end

      teardown do
        teardown_smart_auth
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      test "search entries serialize active medication rows as FHIR MedicationRequest resources" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        resources = JSON.parse(response.body)["entry"].map { |e| e["resource"] }
        refute_empty resources

        lisinopril = resources.find { |r| r.dig("medicationCodeableConcept", "text") == "Lisinopril 10mg" }
        assert lisinopril, "expected seeded Lisinopril order in the bundle"

        assert_equal "MedicationRequest", lisinopril["resourceType"]
        assert_equal "1-1R-O", lisinopril["id"]
        assert_equal "active", lisinopril["status"]
        assert_equal "order", lisinopril["intent"]
        assert_equal "Patient/1", lisinopril.dig("subject", "reference")
        assert_equal "Lisinopril 10mg", lisinopril.dig("medicationCodeableConcept", "text")
      end

      test "search entries omit raw RPMS medication field names" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        JSON.parse(response.body)["entry"].each do |entry|
          resource = entry["resource"]
          refute resource.key?("drug_name"), "gateway drug_name must not appear on the FHIR resource"
          refute resource.key?("sig"), "gateway sig must not appear on the FHIR resource"
        end
      end

      test "search entries use medicationCodeableConcept text without RxNorm when RPMS has no code" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        entries = JSON.parse(response.body)["entry"]
        uncoded = entries.reject { |entry| entry.dig("resource", "medicationReference") }
        refute_empty uncoded, "expected an order without a Medication record"
        uncoded.each do |entry|
          concept = entry.dig("resource", "medicationCodeableConcept")
          assert concept.is_a?(Hash), "expected medicationCodeableConcept on the FHIR resource"
          assert concept["text"].present?
          assert_nil concept["coding"],
                     "RxNorm coding must be absent when the gateway row has no medication code"
        end
        entries.each do |entry|
          resource = entry["resource"]
          refute resource.key?("medicationReference") && resource.key?("medicationCodeableConcept"),
                 "#{resource['id']} carries both medicationReference and medicationCodeableConcept"
        end
      end

      test "an order with an RxNorm-coded Medication references it and has no inline concept" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        metformin = JSON.parse(response.body)["entry"].map { |e| e["resource"] }.find { |r| r["id"] == "1-2R-O" }
        assert metformin, "expected the seeded Metformin order"

        assert_equal "Medication/1-2R-O", metformin.dig("medicationReference", "reference")
        assert_equal "Metformin 500mg", metformin.dig("medicationReference", "display")
        refute metformin.key?("medicationCodeableConcept")
      end

      test "an order whose drug has no RxNorm code keeps the inline concept and no reference" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        lisinopril = JSON.parse(response.body)["entry"].map { |e| e["resource"] }.find { |r| r["id"] == "1-1R-O" }
        assert lisinopril, "expected the seeded Lisinopril order"

        assert_equal "Lisinopril 10mg", lisinopril.dig("medicationCodeableConcept", "text")
        refute lisinopril.key?("medicationReference")
      end

      test "the reference resolves to a Medication carrying the RxNorm code" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers
        reference = JSON.parse(response.body)["entry"].filter_map { |e| e.dig("resource", "medicationReference", "reference") }.first
        assert reference, "expected a medicationReference"

        get "/lakeraven-ehr/#{reference}", headers: @headers

        assert_response :ok
        medication = JSON.parse(response.body)
        assert_equal "Medication", medication["resourceType"]
        assert_equal reference.delete_prefix("Medication/"), medication["id"]
        assert_equal "861007", medication.dig("code", "coding", 0, "code")
        assert_equal "http://www.nlm.nih.gov/research/umls/rxnorm", medication.dig("code", "coding", 0, "system")
        assert_equal "Metformin 500mg", medication.dig("code", "text")
      end

      test "a profile row for an order the active list does not have changes no MedicationRequest" do
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers
        before = JSON.parse(response.body)["entry"].map { |e| e["resource"] }

        RpmsStandIn.answer(RpmsRpc::Medication, :profile, "1", with: [
          { order_id: "2R;O", type: "OP", name: "Metformin 500mg", status: "ACTIVE", rxnorm: "861007", instructions: [], comments: [] },
          { order_id: "77R;O", type: "OP", name: "Aspirin 81mg", status: "ACTIVE", rxnorm: "243670", instructions: [], comments: [] }
        ])
        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_equal before, JSON.parse(response.body)["entry"].map { |e| e["resource"] }
        refute_includes JSON.parse(response.body)["entry"].map { |e| e.dig("resource", "id") }, "1-77R-O"
      end

      test "a profile row whose RxNorm is not digits gives an inline concept and no readable Medication" do
        RpmsStandIn.answer(RpmsRpc::Medication, :profile, "1", with: [
          { order_id: "2R;O", type: "OP", name: "Metformin 500mg", status: "ACTIVE", rxnorm: "N/A", instructions: [], comments: [] },
          { order_id: "1R;O", type: "OP", name: "Lisinopril 10mg", status: "ACTIVE", rxnorm: "123abc", instructions: [], comments: [] }
        ])

        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        resources = JSON.parse(response.body)["entry"].map { |e| e["resource"] }
        refute_empty resources
        resources.each do |resource|
          refute resource.key?("medicationReference"), "#{resource['id']} must stay inline"
          assert resource.dig("medicationCodeableConcept", "text").present?
        end

        get "/lakeraven-ehr/Medication/1-2R-O", headers: @headers
        assert_response :not_found
      end

      DATA_ABSENT_REASON_URL = "http://hl7.org/fhir/StructureDefinition/data-absent-reason"

      # Patient 1's outpatient orders, each as RpmsRpc::Medication.active_for_patient returns it.
      def answer_active_medications(*orders)
        rows = orders.map do |order|
          { order_id: order.fetch(:order_id), type: "OP", name: order.fetch(:name), status: order[:status],
            stop_date: order.fetch(:stop_date, Date.new(2027, 12, 31)),
            instructions: order.fetch(:instructions), comments: [] }
        end
        RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, "1", with: rows)
      end

      test "search entries use data-absent-reason for authoredOn and requester when RPMS does not supply them" do
        answer_active_medications(
          { order_id: "1R;O", name: "Lisinopril 10mg", status: "ACTIVE", instructions: [ "Sig: TAKE 1 TABLET BY MOUTH DAILY" ] },
          { order_id: "42R;O", name: "Metformin 500mg", status: "HOLD", instructions: [ "Sig: TAKE 1 TABLET BY MOUTH TWICE A DAY" ] }
        )

        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        JSON.parse(response.body)["entry"].each do |entry|
          resource = entry["resource"]
          assert resource["intent"].present?, "intent is required on MedicationRequest"
          assert_nil resource["authoredOn"], "authoredOn must be absent, not invented"
          authored_dar = resource.dig("_authoredOn", "extension")&.find { |ext| ext["url"] == DATA_ABSENT_REASON_URL }
          assert authored_dar, "expected data-absent-reason on _authoredOn"
          assert_equal "unknown", authored_dar["valueCode"]
          refute resource.dig("requester", "reference"), "requester reference must be absent, not invented"
          requester_dar = resource.dig("requester", "extension")&.find { |ext| ext["url"] == DATA_ABSENT_REASON_URL }
          assert requester_dar, "expected data-absent-reason on requester"
          assert_equal "unknown", requester_dar["valueCode"]
        end
      end

      test "search entries expose dosageInstruction text from the order's instruction lines" do
        answer_active_medications(
          { order_id: "1R;O", name: "Lisinopril 10mg", status: "ACTIVE",
            instructions: [ "LISINOPRIL 10MG TAB  Qty: 30 for 30 days", "Sig: TAKE 1 TABLET BY MOUTH DAILY" ] }
        )

        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        lisinopril = JSON.parse(response.body)["entry"]
          .map { |e| e["resource"] }
          .find { |r| r.dig("medicationCodeableConcept", "text") == "Lisinopril 10mg" }
        assert lisinopril, "expected seeded Lisinopril order in the bundle"

        assert_equal "LISINOPRIL 10MG TAB  Qty: 30 for 30 days Sig: TAKE 1 TABLET BY MOUTH DAILY",
                     lisinopril.dig("dosageInstruction", 0, "text")
      end

      test "search entry does not map RPMS stop_date to authoredOn or dispense validityPeriod" do
        stop_date = Date.new(2025, 1, 1)
        answer_active_medications(
          { order_id: "99R;O", name: "Aspirin 81mg", status: nil, stop_date: stop_date,
            instructions: [ "Sig: TAKE 1 TABLET BY MOUTH DAILY" ] }
        )

        get "/lakeraven-ehr/MedicationRequest", params: { patient: "1" }, headers: @headers

        assert_response :ok
        resource = JSON.parse(response.body)["entry"]
          .map { |e| e["resource"] }
          .find { |r| r["id"] == "1-99R-O" }
        assert resource, "expected seeded medication with stop_date in the bundle"

        assert_equal "unknown", resource["status"]
        assert_nil resource["authoredOn"]
        authored_dar = resource.dig("_authoredOn", "extension")&.find { |ext| ext["url"] == DATA_ABSENT_REASON_URL }
        assert authored_dar, "expected data-absent-reason on _authoredOn"
        assert_equal "unknown", authored_dar["valueCode"]
        refute resource.dig("dispenseRequest", "validityPeriod"),
               "stop_date must not appear as dispenseRequest.validityPeriod"

        serialized = resource.to_json
        [ stop_date.iso8601, RpmsRpc::FilemanDateParser.format_date(stop_date), "3250101" ].each do |fragment|
          refute_includes serialized, fragment,
                          "stop_date must not leak into FHIR resource (#{fragment})"
        end
      end
    end
  end
end
