# frozen_string_literal: true

require "test_helper"

# GET Provenance/{id} (#1017, first slice): a US Core Provenance derived for a
# served Procedure. The V CPT read returns no entering user and no entry date,
# so the author and `recorded` are stated unknown (data-absent-reason), never
# invented from the performer, the procedure date, the clock or the caller.
class FhirProvenanceReadTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"
  ID = "1-procedure-7001"
  PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-provenance"
  UNKNOWN = { "extension" => [ { "url" => "http://hl7.org/fhir/StructureDefinition/data-absent-reason",
                                 "valueCode" => "unknown" } ] }.freeze

  setup do
    setup_smart_auth(scopes: "system/*.read")
    @saved_options = Rails.application.config.x.lakeraven_ehr
    [ 1, 3 ].each do |dfn|
      RpmsStandIn.answer(RpmsRpc::Procedure, :for_patient, dfn, with: [
        { ien: "7001", visit_ien: "2090061", date: Date.new(2026, 3, 10), cpt_code: "99213",
          name: "Office visit, established", provider: "MARTINEZ,SARAH" }
      ])
    end
    RpmsStandIn.answer(RpmsRpc::Immunization, :for_patient, 1, with: [ { ien: "11", vaccine_display: "Influenza" } ])
  end

  teardown do
    Rails.application.config.x.lakeraven_ehr = @saved_options
    teardown_smart_auth
  end

  def token_for(scopes, owner: 1)
    token = Doorkeeper::AccessToken.create!(application: @oauth_app, scopes: scopes, expires_in: 3600,
                                            resource_owner_id: owner)
    { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
  end

  def read(id, headers: token_for("patient/Provenance.rs patient/Procedure.rs"))
    get "#{ENGINE}/Provenance/#{id}", headers: headers
  end

  test "reads the Provenance derived for a served Procedure, by id" do
    read(ID)

    assert_response :ok, response.body
    assert_equal "application/fhir+json", response.media_type
    body = JSON.parse(response.body)
    assert_equal "Provenance", body["resourceType"]
    assert_equal ID, body["id"]
    assert_equal [ PROFILE ], body.dig("meta", "profile")
    assert_equal [ { "reference" => "Procedure/1-7001" } ], body["target"]
  end

  test "the author and the recorded date are unknown, stated with data-absent-reason" do
    read(ID)

    assert_response :ok, response.body
    body = JSON.parse(response.body)
    assert_not body.key?("recorded")
    assert_equal UNKNOWN, body["_recorded"]
    assert_equal 1, body["agent"].length
    agent = body["agent"].first
    assert_kind_of Hash, agent["type"], "R4 Provenance.agent.type is 0..1, not an array"
    assert_not_kind_of Array, agent["type"]
    assert_equal [ { "system" => "http://terminology.hl7.org/CodeSystem/provenance-participant-type", "code" => "author" } ],
                 agent.dig("type", "coding").map { |c| c.slice("system", "code") }
    assert_equal UNKNOWN, agent["who"]
    assert_not agent["who"].key?("reference")
    assert_not agent["who"].key?("display")
    %w[onBehalfOf activity entity].each { |key| assert_not body.key?(key), key }
  end

  test "no author is invented from the performer, the procedure date or the caller" do
    read(ID)

    assert_response :ok, response.body
    assert_not_includes response.body, "MARTINEZ"
    assert_not_includes response.body, "2026-03-10"
    assert_not_includes response.body, "Practitioner/"
  end

  test "an id that names no record of the patient, an unsupported type or no patient is a 404 OperationOutcome" do
    %w[1-procedure-9999 1-immunization-11 procedure-7001 abc].each do |id|
      read(id)

      assert_response :not_found, id
      assert_equal "application/fhir+json", response.media_type, id
      assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"], id
    end
  end

  test "Provenance and target read scopes read it; a missing Provenance or target scope is refused" do
    read(ID, headers: token_for("patient/Provenance.rs patient/Procedure.rs"))
    assert_response :ok

    read(ID, headers: token_for("patient/Procedure.rs patient/Patient.rs"))
    assert_response :forbidden

    read(ID, headers: token_for("patient/Provenance.rs"))
    assert_response :forbidden
  end

  test "no token is a 401" do
    get "#{ENGINE}/Provenance/#{ID}"

    assert_response :unauthorized
  end

  test "another patient's record is refused exactly as the Procedure read is" do
    headers = token_for("patient/Provenance.rs patient/Procedure.rs")
    get "#{ENGINE}/Procedure/3-7001", headers: headers
    procedure_status = response.status

    get "#{ENGINE}/Provenance/3-procedure-7001", headers: headers

    assert_equal 403, procedure_status
    assert_equal procedure_status, response.status
    assert_not_includes response.body, "Provenance\""
  end

  test "with the fhir_api surface closed the route is not recognised and the host answers its own 404" do
    options = ActiveSupport::OrderedOptions.new
    options[:open_disclosure_surfaces] = %i[bulk_export ccda]
    Rails.application.config.x.lakeraven_ehr = options

    assert_raises(ActionController::RoutingError) do
      Lakeraven::EHR::Engine.routes.recognize_path("/Provenance/#{ID}")
    end
    read(ID, headers: @headers)

    assert_response :not_found
    assert_not_includes response.body, "resourceType"
  end

  test "the CapabilityStatement declares Provenance read only, with the US Core profile" do
    get "#{ENGINE}/metadata"

    provenance = JSON.parse(response.body).dig("rest", 0, "resource").find { |r| r["type"] == "Provenance" }
    assert provenance, "Provenance is not declared"
    assert_equal [ "read" ], provenance["interaction"].map { |i| i["code"] }
    assert_includes provenance["supportedProfile"], PROFILE
  end

  test "SMART discovery lists system/Provenance.r" do
    get "#{ENGINE}/.well-known/smart-configuration"

    assert_includes JSON.parse(response.body).fetch("scopes_supported"), "system/Provenance.r"
  end

  test "a stored Provenance revincluded on a Patient search serves agent.type as an object" do
    Lakeraven::EHR::ProvenanceStore.instance.add(Lakeraven::EHR::Provenance.new(
      target_type: "Patient", target_id: "rpms-1", recorded: Time.current, activity: "CREATE",
      agent_type: "author", agent_who_type: "Practitioner", agent_who_id: "rpms-101"
    ))

    get "#{ENGINE}/Patient", params: { _id: "1", _revinclude: "Provenance:target" },
      headers: token_for("patient/Patient.rs patient/Provenance.rs", owner: 1)

    assert_response :ok, response.body
    included = JSON.parse(response.body)["entry"].select { |e| e.dig("search", "mode") == "include" }
    assert_not_empty included
    type = included.first.dig("resource", "agent", 0, "type")
    assert_kind_of Hash, type
    assert_equal [ { "system" => "http://terminology.hl7.org/CodeSystem/provenance-participant-type", "code" => "author" } ],
                 type["coding"].map { |c| c.slice("system", "code") }
  end

  test "the controller has no index and rate-limits only show" do
    assert_not_includes Lakeraven::EHR::ProvenancesController.action_methods, "index"
    assert_equal [ "show" ], Lakeraven::EHR::ProvenancesController.rate_limited_actions
  end
end
