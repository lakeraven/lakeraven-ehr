# frozen_string_literal: true

require "test_helper"
require_relative "../dummy/lib/lakeraven_demo_seeds"

# GET Medication/{id} (#1023): the Medication a MedicationRequest references.
# Read only, patient-scoped by the id (like Condition), under the type's own
# scope: patient/Medication.rs or user/Medication.rs.
class MedicationReadTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"

  setup do
    @original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! do |rpms|
      LakeravenDemoSeeds.seed(rpms)
      rpms.answer(RpmsRpc::Medication, :profile, 2, with: [
        { order_id: "21R;O", type: "OP", name: "Atorvastatin 20mg", status: "ACTIVE", rxnorm: "617310",
          instructions: [], comments: [] }
      ])
    end
    @oauth_app = Doorkeeper::Application.create!(
      name: "test", redirect_uri: "https://example.test/callback", scopes: "system/*.read", confidential: true
    )
  end

  teardown do
    teardown_smart_auth
    RpmsRpc.configure { |c| c.client = @original_client }
  end

  def token_headers(scopes, owner)
    token = Doorkeeper::AccessToken.create!(
      application: @oauth_app, scopes: scopes, expires_in: 3600, resource_owner_id: owner
    )
    { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
  end

  test "a patient-scoped token with patient/Medication.rs reads its own patient's Medication" do
    get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("patient/Medication.rs", 1)

    assert_response :ok
    assert_equal "application/fhir+json", response.media_type
    body = JSON.parse(response.body)
    assert_equal "Medication", body["resourceType"]
    assert_equal "1-2R-O", body["id"]
    assert_equal "861007", body.dig("code", "coding", 0, "code")
  end

  test "a user/Medication.rs token reads a Medication" do
    get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("user/Medication.rs", nil)

    assert_response :ok
  end

  test "the read is the Medication served under the patient-scoped id" do
    get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("system/*.read", nil)

    assert_response :ok
    assert_equal(
      { "resourceType" => "Medication", "id" => "1-2R-O",
        "code" => { "coding" => [ { "system" => "http://www.nlm.nih.gov/research/umls/rxnorm", "code" => "861007" } ],
                    "text" => "Metformin 500mg" } },
      JSON.parse(response.body)
    )
  end

  test "a patient-scoped token for patient 1 is refused another patient's Medication" do
    before = RpmsRpc.client.received_calls.length

    get "#{ENGINE}/Medication/2-21R-O", headers: token_headers("patient/Medication.rs", 1)

    assert_includes [ 403, 404 ], response.status
    assert_equal before, RpmsRpc.client.received_calls.length, "RPMS must not be asked for another patient's record"
  end

  test "a token without any Medication scope is refused with 403" do
    get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("patient/MedicationRequest.rs", 1)

    assert_response :forbidden
  end

  test "a search scope alone does not read a Medication" do
    get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("patient/Medication.s", 1)

    assert_response :forbidden
  end

  test "an id that names no patient is a 404" do
    get "#{ENGINE}/Medication/abc", headers: token_headers("patient/Medication.rs", 1)

    assert_response :not_found
  end

  test "an id of the patient's that matches no Medication is a 404" do
    get "#{ENGINE}/Medication/1-99R-O", headers: token_headers("patient/Medication.rs", 1)

    assert_response :not_found
    assert_equal "not-found", JSON.parse(response.body).dig("issue", 0, "code")
  end

  test "a request without a token is 401" do
    get "#{ENGINE}/Medication/1-2R-O"

    assert_response :unauthorized
  end

  test "Medication has no search endpoint" do
    get "#{ENGINE}/Medication", params: { patient: "1" }, headers: token_headers("system/*.read", nil)

    assert_response :not_found
  end

  test "a Medication read is on the patient's accounting of disclosures" do
    get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("system/*.read", nil)

    assert_response :ok
    audit = Lakeraven::EHR::AuditEvent.order(:id).last
    assert_equal [ "Patient", "1" ], [ audit.entity_type, audit.entity_identifier ]
  end
end
