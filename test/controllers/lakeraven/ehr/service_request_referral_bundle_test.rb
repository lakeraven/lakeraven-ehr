# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # GET /ServiceRequest/:id/$referral-bundle (#255 slice): a collection Bundle
    # with exactly the referral ServiceRequest and its Patient.
    class ServiceRequestReferralBundleTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      BASE = "/lakeraven-ehr"
      ABSENT = Object.new.freeze

      setup do
        @saved_options = Rails.application.config.x.lakeraven_ehr
        setup_smart_auth(scopes: "system/*.read")
      end

      teardown do
        Rails.application.config.x.lakeraven_ehr = @saved_options
        teardown_smart_auth
        RpmsStandIn.install_baseline!
      end

      test "GET $referral-bundle returns a collection Bundle with ServiceRequest and Patient entries" do
        id = seed_referral_and_id(ien: "2551", status: "A")
        get referral_bundle_path(id), headers: @headers

        assert_response :ok
        assert_equal "application/fhir+json", response.media_type

        body = JSON.parse(response.body)
        assert_equal "Bundle", body["resourceType"]
        assert_equal "collection", body["type"]
        assert body["timestamp"].present?, "Bundle should include a timestamp"
        assert_equal 2, body["entry"].length

        types = body["entry"].map { |entry| entry.dig("resource", "resourceType") }.sort
        assert_equal %w[Patient ServiceRequest], types

        body["entry"].each do |entry|
          resource = entry.fetch("resource")
          refute entry.key?("search"), "collection entries must not carry search"
          full_url = entry.fetch("fullUrl")
          assert full_url.start_with?("http"), "fullUrl should be absolute"
          assert_match %r{/#{resource['resourceType']}/#{Regexp.escape(resource['id'])}\z},
                       URI.parse(full_url).path
        end
      end

      test "bundle entries match standalone ServiceRequest and Patient reads" do
        id = seed_referral_and_id(ien: "2552", status: "A", purpose: "Cardiology")
        get referral_bundle_path(id), headers: @headers
        assert_response :ok
        bundle = JSON.parse(response.body)

        get "#{BASE}/ServiceRequest/#{id}", headers: @headers
        assert_response :ok
        service_request = JSON.parse(response.body)

        patient_id = bundle["entry"].find { |e| e.dig("resource", "resourceType") == "Patient" }.dig("resource", "id")
        get "#{BASE}/Patient/#{patient_id}", headers: @headers
        assert_response :ok
        patient = JSON.parse(response.body)

        bundle_sr = bundle["entry"].find { |e| e.dig("resource", "resourceType") == "ServiceRequest" }["resource"]
        bundle_patient = bundle["entry"].find { |e| e.dig("resource", "resourceType") == "Patient" }["resource"]

        assert_equal service_request, bundle_sr
        assert_equal patient, bundle_patient
      end

      test "ServiceRequest subject.reference names the Patient entry id (dfn)" do
        id = seed_referral_and_id(ien: "2553", status: "A")
        get referral_bundle_path(id), headers: @headers
        bundle = JSON.parse(response.body)

        patient = bundle["entry"].find { |e| e.dig("resource", "resourceType") == "Patient" }["resource"]
        service_request = bundle["entry"].find { |e| e.dig("resource", "resourceType") == "ServiceRequest" }["resource"]

        assert_equal "Patient/#{patient['id']}", service_request.dig("subject", "reference")
      end

      test "bundle includes only ServiceRequest and Patient even when other clinical data exists" do
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [
          { ien: "7", status: "A", icd_code: "E11.9", description: "Type 2 diabetes mellitus", inactive_icd: false }
        ])
        RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, 1, with: {
          assessed: true, nka: false,
          allergies: [ { ien: "7", allergen: "Penicillin", severity: nil, signs: nil, altered: false } ]
        })
        RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1,
          with: [ { order_id: "7R;O", type: "OP", name: "METFORMIN 500MG TAB", status: "ACTIVE",
                    stop_date: Date.new(2027, 12, 31), instructions: [], comments: [] } ])

        id = seed_referral_and_id(ien: "2554", status: "A")
        get referral_bundle_path(id), headers: @headers
        assert_response :ok

        types = JSON.parse(response.body)["entry"].map { |entry| entry.dig("resource", "resourceType") }
        assert_equal %w[ServiceRequest Patient].sort, types.sort
        refute_includes types, "Condition"
        refute_includes types, "AllergyIntolerance"
        refute_includes types, "MedicationRequest"
      end

      test "referral without purpose or reason omits reasonCode and reasonReference on ServiceRequest" do
        id = seed_referral_and_id(ien: "2555", status: "A")
        get referral_bundle_path(id), headers: @headers
        assert_response :ok

        service_request = JSON.parse(response.body)["entry"]
          .find { |e| e.dig("resource", "resourceType") == "ServiceRequest" }["resource"]

        refute service_request.key?("reasonCode")
        refute service_request.key?("reasonReference")
        assert_equal 2, JSON.parse(response.body)["entry"].length
      end

      test "request without Authorization returns 401" do
        id = seed_referral_and_id(ien: "2556", status: "A")
        get referral_bundle_path(id)
        assert_response :unauthorized
      end

      test "token without ServiceRequest read scope returns 403" do
        teardown_smart_auth
        setup_smart_auth(scopes: "system/Patient.read")
        id = seed_referral_and_id(ien: "2557", status: "A")

        get referral_bundle_path(id), headers: @headers
        assert_response :forbidden
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
      end

      test "token with ServiceRequest read but not Patient read returns 403 OperationOutcome, never a partial Bundle" do
        teardown_smart_auth
        setup_smart_auth(scopes: "system/ServiceRequest.read")
        id = seed_referral_and_id(ien: "2558", status: "A")

        get referral_bundle_path(id), headers: @headers
        assert_response :forbidden
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        refute_equal "Bundle", body["resourceType"]
      end

      test "patient-bound token for a different patient is refused like ServiceRequest show and returns no Bundle" do
        id = seed_referral_and_id(ien: "2559", status: "A")
        token = Doorkeeper::AccessToken.create!(
          application: @oauth_app, scopes: "patient/ServiceRequest.read patient/Patient.read",
          expires_in: 3600, resource_owner_id: 999
        )
        headers = { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }

        get "#{BASE}/ServiceRequest/#{id}", headers: headers
        show_status = response.status
        assert_includes [ 403, 404 ], show_status

        get referral_bundle_path(id), headers: headers
        assert_equal show_status, response.status
        refute_includes response.body, "Bundle"
      end

      test "unknown referral id for a real patient returns 404 OperationOutcome" do
        seed_referral_and_id(ien: "2560", status: "A")
        get referral_bundle_path("1-99999"), headers: @headers

        assert_response :not_found
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
      end

      test "an id that names no patient returns 404" do
        %w[99999 abc 0-1 -1].each do |id|
          get referral_bundle_path(id), headers: @headers
          assert_response :not_found, id
        end
      end

      test "when the referral's patient cannot be read returns 404 OperationOutcome, not a ServiceRequest-only Bundle" do
        id = seed_referral_and_id(ien: "2561", status: "A")
        RpmsStandIn.answer(RpmsRpc::Patient, :find, 1, with: nil)

        get referral_bundle_path(id), headers: @headers
        assert_response :not_found
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        refute_equal "Bundle", body["resourceType"]
      end

      test "fails closed when Part2EgressFilter returns nil" do
        id = seed_referral_and_id(ien: "2562", status: "A")
        stub_egress_filter(->(_payload) { nil }) do
          get referral_bundle_path(id), headers: @headers
        end

        assert_response :service_unavailable
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        refute body.key?("entry")
      end

      test "with fhir_api closed the route answers 404 with no Authorization header" do
        configure_surfaces(ABSENT)
        id = seed_referral_and_id(ien: "2563", status: "A")

        get referral_bundle_path(id)
        assert_response :not_found
        refute_equal "application/fhir+json", response.media_type
        refute_includes response.body, "Anderson"
        refute_includes response.body, "collection"

        get referral_bundle_path(id), headers: @headers
        assert_response :not_found
        refute_equal "application/fhir+json", response.media_type
        refute_includes response.body, "Anderson"
        refute_includes response.body, "collection"
      end

      test "a successful referral bundle read records an AuditEvent against the Patient" do
        id = seed_referral_and_id(ien: "2564", status: "A")
        before = AuditEvent.count

        get referral_bundle_path(id), headers: @headers
        assert_response :ok

        assert_operator AuditEvent.count, :>, before
        audit = AuditEvent.order(:id).last
        assert_equal [ "Patient", "1" ], [ audit.entity_type, audit.entity_identifier ]
      end

      private

      def referral_bundle_path(id)
        "#{BASE}/ServiceRequest/#{id}/$referral-bundle"
      end

      def seed_referral_and_id(ien:, status:, purpose: nil)
        row = { ien: ien, status: status }
        row[:purpose] = purpose if purpose
        RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ row ])
        FHIR::PatientScopedId.build(1, ien)
      end

      def configure_surfaces(value)
        options = ActiveSupport::OrderedOptions.new
        options[:open_disclosure_surfaces] = value unless value.equal?(ABSENT)
        Rails.application.config.x.lakeraven_ehr = options
      end

      def stub_egress_filter(implementation)
        filter = Part2EgressFilter.singleton_class
        original = filter.instance_method(:call)
        filter.define_method(:call, &implementation)
        yield
      ensure
        filter.define_method(:call, original)
      end
    end
  end
end