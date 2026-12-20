# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # RelatedPerson read by id (#1022): the front desk's emergency contact and
    # next of kin, served as US Core RelatedPerson under "<dfn>-emergency-contact"
    # and "<dfn>-next-of-kin". No search; a patient with nothing on file has none.
    class RelatedPeopleControllerTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-relatedperson"
      CONTACT = {
        name: "TESTCONTACT,ALEX QUINN", relationship: { ien: 22, name: "SPOUSE" }, other_relationship: "",
        address_line1: "1 TEST ST", address_line2: "UNIT 2", address_line3: "", city: "TESTVILLE",
        state: { ien: 48, name: "WASHINGTON" }, zip: "12345", phone: "555-555-0100", phone_work: "555-555-0101"
      }.freeze
      NEXT_OF_KIN = CONTACT.merge(name: "TESTKIN,SAM", relationship: nil, other_relationship: "COUSIN").freeze

      setup do
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install!
        setup_smart_auth(scopes: "user/RelatedPerson.read")
        AuditEvent.delete_all
      end

      teardown do
        AuditEvent.delete_all
        teardown_smart_auth
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      def contacts(dfn: 1, emergency: CONTACT, next_of_kin: NEXT_OF_KIN)
        RpmsStandIn.answer(PatientProfileGateway, :contacts, dfn, with: { emergency: emergency, next_of_kin: next_of_kin })
      end

      def read(id, headers: @headers) = get("/lakeraven-ehr/RelatedPerson/#{id}", headers: headers)

      def bound_headers(scopes, dfn)
        token = Doorkeeper::AccessToken.create!(application: @oauth_app, scopes: scopes, expires_in: 3600,
                                                resource_owner_id: dfn)
        { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
      end

      def blanks(value, path = [])
        case value
        when Hash then value.flat_map { |k, v| blanks(v, path + [ k ]) }
        when Array then (value.empty? ? [ path ] : []) + value.each_with_index.flat_map { |v, i| blanks(v, path + [ i ]) }
        else value.nil? || value == "" ? [ path ] : []
        end
      end

      test "serves the emergency contact as US Core RelatedPerson" do
        contacts
        read("1-emergency-contact")

        assert_response :ok
        assert_equal "application/fhir+json", response.media_type
        body = JSON.parse(response.body)
        assert_equal [ "RelatedPerson", "1-emergency-contact", true, "Patient/1" ],
                     body.values_at("resourceType", "id", "active").push(body.dig("patient", "reference"))
        assert_equal [ PROFILE ], body.dig("meta", "profile")
        assert_equal({ "system" => "http://terminology.hl7.org/CodeSystem/v2-0131", "code" => "C",
                       "display" => "Emergency Contact" }, body.dig("relationship", 0, "coding", 0))
        assert_equal [ { "text" => "SPOUSE" } ], body["relationship"].drop(1)
        assert_equal [ { "family" => "TESTCONTACT", "given" => %w[ALEX QUINN], "text" => "TESTCONTACT,ALEX QUINN" } ],
                     body["name"]
        assert_equal [ { "system" => "phone", "value" => "555-555-0100", "use" => "home" },
                       { "system" => "phone", "value" => "555-555-0101", "use" => "work" } ], body["telecom"]
        assert_equal [ { "line" => [ "1 TEST ST", "UNIT 2" ], "city" => "TESTVILLE", "state" => "WASHINGTON",
                         "postalCode" => "12345" } ], body["address"]
        assert_empty blanks(body)
      end

      test "serves the next of kin, with the free-text relationship" do
        contacts
        read("1-next-of-kin")

        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal "1-next-of-kin", body["id"]
        assert_equal [ "N", "Next-of-Kin" ], body.dig("relationship", 0, "coding", 0).values_at("code", "display")
        assert_equal [ { "text" => "COUSIN" } ], body["relationship"].drop(1)
      end

      test "a contact with no address on file has no address element" do
        contacts(emergency: { name: "TESTCONTACT,ALEX", phone: "555-555-0100" })
        read("1-emergency-contact")

        assert_response :ok
        body = JSON.parse(response.body)
        refute body.key?("address")
        assert_empty blanks(body)
      end

      test "a contact that is not on file is a 404, the other still reads" do
        contacts(emergency: {})
        read("1-emergency-contact")
        assert_response :not_found
        assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]

        read("1-next-of-kin")
        assert_response :ok

        contacts(emergency: {}, next_of_kin: {})
        %w[1-emergency-contact 1-next-of-kin].each do |id|
          read(id)
          assert_response :not_found
        end
      end

      %w[1-spouse 1-emergency 1-next_of_kin emergency-contact 0-emergency-contact abc].each do |id|
        test "#{id} is a 404 and RPMS is not asked" do
          contacts
          read(id)

          assert_response :not_found
          assert_empty RpmsStandIn.calls(PatientProfileGateway, :contacts)
        end
      end

      test "a token bound to patient 1 reads patient 1 and is refused patient 2's contact" do
        contacts
        contacts(dfn: 2)
        headers = bound_headers("patient/RelatedPerson.read", 1)

        read("1-emergency-contact", headers: headers)
        assert_response :ok

        read("2-emergency-contact", headers: headers)
        assert_response :forbidden
        assert_empty RpmsStandIn.calls(PatientProfileGateway, :contacts).select { |c| c[:args].map(&:to_s) == [ "2" ] }
      end

      test "a token without a RelatedPerson read scope is refused" do
        contacts
        read("1-emergency-contact", headers: bound_headers("user/Patient.read", 1))

        assert_response :forbidden
      end

      test "a successful read is recorded against the patient" do
        contacts
        assert_difference -> { AuditEvent.count }, 1 do
          read("1-emergency-contact")
        end

        event = AuditEvent.recent.first
        assert_equal [ "Patient", "1" ], [ event.entity_type, event.entity_identifier ]
      end

      test "the CapabilityStatement declares a read-only RelatedPerson" do
        get "/lakeraven-ehr/metadata"

        assert_response :ok
        entry = JSON.parse(response.body).dig("rest", 0, "resource").find { |r| r["type"] == "RelatedPerson" }
        assert entry, "RelatedPerson is not declared"
        assert_equal [ { "code" => "read" } ], entry["interaction"]
        assert_equal [ PROFILE ], entry["supportedProfile"]
        assert entry["documentation"].present?
      end
    end
  end
end
