# frozen_string_literal: true

require "test_helper"
require_relative "../dummy/lib/lakeraven_demo_seeds"

# _include=MedicationRequest:medication (#1023): US Core 6.1.0 requires a
# server that references an external Medication to support it. Plus the rules
# that decide which orders have a Medication at all: agreeing profile rows, a
# well-shaped RxNorm code, an order on the active list, and a profile that
# can be read.
class MedicationRequestIncludeMedicationTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"
  INCLUDE = "MedicationRequest:medication"

  setup do
    @original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! do |rpms|
      LakeravenDemoSeeds.seed(rpms)
      rpms.answer(RpmsRpc::Medication, :active_for_patient, 2, with: [
        { order_id: "21R;O", type: "OP", name: "Atorvastatin 20mg", status: "ACTIVE", stop_date: nil,
          instructions: [], comments: [] }
      ])
      rpms.answer(RpmsRpc::Medication, :profile, 2, with: [
        profile_row("21R;O", "Atorvastatin 20mg", "617310")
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

  def token_headers(scopes, owner = nil)
    token = Doorkeeper::AccessToken.create!(
      application: @oauth_app, scopes: scopes, expires_in: 3600, resource_owner_id: owner
    )
    { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
  end

  def profile_row(order_id, name, rxnorm)
    { order_id: order_id, type: "OP", name: name, status: "ACTIVE", rxnorm: rxnorm, ndc: nil,
      instructions: [], comments: [] }
  end

  def answer_profile(dfn, *rows)
    RpmsStandIn.answer(RpmsRpc::Medication, :profile, dfn, with: rows)
  end

  def bundle = JSON.parse(response.body)

  def entries_with_mode(mode)
    bundle.fetch("entry", []).select { |e| e.dig("search", "mode") == mode }
  end

  def search(headers, patient: "1", include: INCLUDE)
    get "#{ENGINE}/MedicationRequest", params: { patient: patient, _include: include }, headers: headers
  end

  def search_requests(patient: "1", headers: token_headers("system/*.read"))
    get "#{ENGINE}/MedicationRequest", params: { patient: patient }, headers: headers
    bundle.fetch("entry", []).map { |e| e["resource"] }
  end

  # -- declaration -------------------------------------------------------------

  test "SearchCapabilities declares MedicationRequest:medication with target Medication at medicationReference" do
    include = Lakeraven::EHR::FHIR::SearchCapabilities.includes_for("MedicationRequest")[INCLUDE]

    refute_nil include, "MedicationRequest:medication must be a declared include"
    assert_equal "Medication", include.target
    assert_includes include.paths, %i[medicationReference reference]
  end

  test "the capability fragment lists the include among the MedicationRequest searchInclude" do
    caps = Lakeraven::EHR::FHIR::SearchCapabilities.resource_capabilities("MedicationRequest")

    assert_includes caps[:searchInclude], INCLUDE
  end

  test "/metadata lists the include on MedicationRequest" do
    get "#{ENGINE}/metadata"

    assert_response :ok
    resource = JSON.parse(response.body)["rest"].first["resource"].find { |r| r["type"] == "MedicationRequest" }
    assert_includes resource["searchInclude"], INCLUDE
  end

  # -- behaviour -----------------------------------------------------------------

  test "_include=MedicationRequest:medication adds the Medication once, mode include, beside the match" do
    search(token_headers("system/*.read"))

    assert_response :ok
    included = entries_with_mode("include").map { |e| e["resource"] }
    assert_equal [ [ "Medication", "1-2R-O" ] ], included.map { |r| [ r["resourceType"], r["id"] ] }
    assert_equal "861007", included.first.dig("code", "coding", 0, "code")
    matches = entries_with_mode("match").map { |e| e["resource"] }
    assert_equal %w[MedicationRequest MedicationRequest], matches.map { |r| r["resourceType"] }
    assert_equal [ "Medication/1-2R-O" ], matches.filter_map { |r| r.dig("medicationReference", "reference") }
    assert_equal 2, bundle["total"], "included resources are outside total"
  end

  test "the Lisinopril order, which is inline, adds nothing" do
    search(token_headers("system/*.read"))

    assert_response :ok
    matches = entries_with_mode("match").map { |e| e["resource"] }
    inline = matches.find { |r| r["medicationCodeableConcept"] }
    assert_includes inline.dig("medicationCodeableConcept", "text"), "Lisinopril"
    assert_equal 1, entries_with_mode("include").length
  end

  test "a repeated _include value still includes each Medication once" do
    # The include repeated must not repeat the entry.
    get "#{ENGINE}/MedicationRequest?patient=1&_include=#{INCLUDE}&_include=#{INCLUDE}",
        headers: token_headers("system/*.read")

    ids = entries_with_mode("include").map { |e| e.dig("resource", "id") }
    assert_equal %w[1-2R-O], ids
  end

  test "a token without Medication read gets the matches and no Medication, with a withheld outcome" do
    search(token_headers("patient/MedicationRequest.rs", 1))

    assert_response :ok
    assert_equal 2, entries_with_mode("match").length
    assert_empty entries_with_mode("include")
    outcome = entries_with_mode("outcome").map { |e| e["resource"] }
    assert_equal [ "OperationOutcome" ], outcome.map { |r| r["resourceType"] }
    assert_includes outcome.first.dig("issue", 0, "diagnostics"), "Medication"
  end

  test "a patient-scoped token with Medication read includes only its own patient's Medication" do
    search(token_headers("patient/MedicationRequest.rs patient/Medication.rs", 1))

    assert_response :ok
    ids = entries_with_mode("include").map { |e| e.dig("resource", "id") }
    assert_equal %w[1-2R-O], ids
    assert(ids.all? { |id| id.start_with?("1-") })
  end

  test "a patient-scoped token for patient 1 searching patient 2 gets no Medication of patient 2" do
    search(token_headers("patient/MedicationRequest.rs patient/Medication.rs", 1), patient: "2")

    # The compartment check refuses the search outright; if that ever relaxes, no
    # entry may carry patient 2's Medication.
    refute(entries_with_mode("include").any? { |e| e.dig("resource", "id").to_s.start_with?("2-") })
  end

  test "a Medication of patient 2 is included for a system token searching patient 2, under patient 2's ids" do
    search(token_headers("system/*.read"), patient: "2")

    assert_response :ok
    assert_equal %w[2-21R-O], entries_with_mode("include").map { |e| e.dig("resource", "id") }
  end

  # -- conflicting profile rows --------------------------------------------------

  test "two profile rows for one order that disagree give no Medication whatever the row order" do
    a = profile_row("2R;O", "Metformin 500mg", "861007")
    b = profile_row("2R;O", "Metformin 500mg", "999999")
    [ [ a, b ], [ b, a ] ].each do |rows|
      answer_profile(1, *rows, profile_row("1R;O", "Lisinopril 10mg", nil))
      headers = token_headers("system/*.read")

      get "#{ENGINE}/Medication/1-2R-O", headers: headers
      assert_response :not_found

      requests = search_requests(headers: headers)
      assert_empty requests.filter_map { |r| r["medicationReference"] }
      metformin = requests.find { |r| r.dig("medicationCodeableConcept", "text").to_s.include?("Metformin") }
      refute_nil metformin, "the MedicationRequest keeps the inline concept"
    end
  end

  test "identical duplicate profile rows collapse to one Medication" do
    row = profile_row("2R;O", "Metformin 500mg", "861007")
    answer_profile(1, row, row.dup)
    headers = token_headers("system/*.read")

    get "#{ENGINE}/Medication/1-2R-O", headers: headers
    assert_response :ok
    assert_equal "861007", JSON.parse(response.body).dig("code", "coding", 0, "code")

    search(headers)
    assert_equal %w[1-2R-O], entries_with_mode("include").map { |e| e.dig("resource", "id") }
  end

  # -- RxNorm code shape ---------------------------------------------------------

  %w[0 000 0861007].each do |bad|
    test "rxnorm #{bad.inspect} gives no Medication and the order stays inline" do
      answer_profile(1, profile_row("2R;O", "Metformin 500mg", bad))
      headers = token_headers("system/*.read")

      get "#{ENGINE}/Medication/1-2R-O", headers: headers
      assert_response :not_found

      requests = search_requests(headers: headers)
      assert_empty requests.filter_map { |r| r["medicationReference"] }
      assert_equal 2, requests.count { |r| r["medicationCodeableConcept"] }
    end
  end

  # -- the active list -----------------------------------------------------------

  test "a profile-only row, not on the active list, is not a readable Medication" do
    answer_profile(1, profile_row("2R;O", "Metformin 500mg", "861007"),
                   profile_row("77R;O", "Discontinued 5mg", "123456"))
    headers = token_headers("system/*.read")

    get "#{ENGINE}/Medication/1-77R-O", headers: headers

    assert_response :not_found
  end

  test "the Medication read serves exactly the Medications the MedicationRequests reference" do
    answer_profile(1, profile_row("2R;O", "Metformin 500mg", "861007"),
                   profile_row("77R;O", "Discontinued 5mg", "123456"))
    headers = token_headers("system/*.read")

    referenced = search_requests(headers: headers).filter_map { |r| r.dig("medicationReference", "reference") }
    assert_equal [ "Medication/1-2R-O" ], referenced
    referenced.each do |reference|
      get "#{ENGINE}/#{reference}", headers: headers
      assert_response :ok
    end
    get "#{ENGINE}/Medication/1-77R-O", headers: headers
    assert_response :not_found
  end

  # -- failure policy (fail closed) ------------------------------------------------
  # An RPMS failure on a FHIR search is not caught by the engine: it reaches the
  # integration stack as the exception (fhir_search_sort_include_test.rb asserts
  # ConnectionError the same way). So a profile that raises must raise here, never
  # answer 200 with inline-only content that reads as complete.

  def failing_profile!
    RpmsStandIn.answer(RpmsRpc::Medication, :profile, 1) { |*| raise RpmsRpc::Client::RpcError, "GETRXS failed" }
  end

  test "a MedicationRequest search is not served as complete when the profile read fails" do
    failing_profile!

    served = nil
    begin
      get "#{ENGINE}/MedicationRequest", params: { patient: "1" }, headers: token_headers("system/*.read")
      served = response.status
    rescue RpmsRpc::Client::RpcError
      served = :raised
    end

    refute_equal 200, served, "a failed profile read must not be a 200 with inline-only content"
  end

  test "a MedicationRequest search with _include is not served as complete when the profile read fails" do
    failing_profile!

    assert_raises(RpmsRpc::Client::RpcError) { search(token_headers("system/*.read")) }
  end

  test "a Medication read is not served when the profile read fails" do
    failing_profile!

    assert_raises(RpmsRpc::Client::RpcError) do
      get "#{ENGINE}/Medication/1-2R-O", headers: token_headers("system/*.read")
    end
  end
end
