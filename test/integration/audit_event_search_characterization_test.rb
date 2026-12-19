# frozen_string_literal: true

require "test_helper"

# What GET /AuditEvent answers today for patient narrowing, ordering and
# totals, pinned before the search moves into AuditEventQuery (#263). The
# refactor must leave every one of these unchanged.
#
# Already pinned elsewhere and not repeated here: a patient-bound token naming
# its own patient sees only its Patient-typed rows (FhirApiAuthorizationTest),
# -date and -_id ordering (FhirSearchSortIncludeTest), the default page of 20
# and page stability while reads add rows (FhirSearchPagingTest).
class AuditEventSearchCharacterizationTest < ActionDispatch::IntegrationTest
  setup do
    Lakeraven::EHR::AuditEvent.delete_all
    @base_time = Time.zone.parse("2026-01-01 12:00:00")
  end

  teardown do
    Doorkeeper::AccessToken.delete_all
    Doorkeeper::Application.delete_all
  end

  test "an unbound token's ?patient= returns only that patient's Patient-typed rows" do
    own = audit_row!("Patient", "5")
    audit_row!("Encounter", "5")
    audit_row!("AmendmentRequest", "5")
    audit_row!("Patient", "6")
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "5" }, headers: @headers

    assert_response :ok
    assert_equal [ own.id.to_s ], match_ids
    assert_equal 1, bundle["total"]
  end

  test "?patient=Patient/5 is the same compartment as ?patient=5" do
    own = audit_row!("Patient", "5")
    audit_row!("Patient", "6")
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "Patient/5" }, headers: @headers

    assert_response :ok
    assert_equal [ own.id.to_s ], match_ids
    assert_equal 1, bundle["total"]
  end

  test "?patient=Patient/ with an unbound token is an empty bundle" do
    audit_row!("Patient", "5")
    audit_row!("Patient", "6")
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "Patient/" }, headers: @headers

    assert_response :ok
    assert_equal "searchset", bundle["type"]
    assert_equal 0, bundle["total"]
    assert_empty bundle.fetch("entry", [])
  end

  test "an empty ?patient= with an unbound token does not narrow" do
    audit_row!("Patient", "5")
    audit_row!("Encounter", "6")
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "", _count: "100" }, headers: @headers

    assert_response :ok
    assert_operator bundle["total"], :>=, 2
    assert_includes response.body, "Patient/5"
    assert_includes response.body, "Encounter/6"
  end

  test "a patient-bound token naming another patient is refused" do
    audit_row!("Patient", "1")
    token!("patient/*.read", resource_owner_id: 999)

    get "/lakeraven-ehr/AuditEvent", params: { patient: "1" }, headers: @headers

    assert_response :forbidden
    refute_includes response.body, "Patient/1"
  end

  test "a patient-bound token naming another patient by reference is refused" do
    audit_row!("Patient", "1")
    token!("patient/*.read", resource_owner_id: 999)

    get "/lakeraven-ehr/AuditEvent", params: { patient: "Patient/1" }, headers: @headers

    assert_response :forbidden
    refute_includes response.body, "Patient/1"
  end

  test "the default order is oldest first with id breaking ties" do
    late = audit_row!("Patient", "5", at: @base_time + 2.minutes)
    tie_a = audit_row!("Patient", "5", at: @base_time)
    tie_b = audit_row!("Patient", "5", at: @base_time)
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "5" }, headers: @headers

    assert_response :ok
    assert_equal [ tie_a.id, tie_b.id, late.id ].map(&:to_s), match_ids
  end

  test "_sort=date is oldest first" do
    late = audit_row!("Patient", "5", at: @base_time + 2.minutes)
    early = audit_row!("Patient", "5", at: @base_time)
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "5", _sort: "date" }, headers: @headers

    assert_response :ok
    assert_equal [ early.id, late.id ].map(&:to_s), match_ids
  end

  test "_sort=-date is newest first with id ascending on ties" do
    early = audit_row!("Patient", "5", at: @base_time)
    tie_a = audit_row!("Patient", "5", at: @base_time + 1.minute)
    tie_b = audit_row!("Patient", "5", at: @base_time + 1.minute)
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "5", _sort: "-date" }, headers: @headers

    assert_response :ok
    assert_equal [ tie_a.id, tie_b.id, early.id ].map(&:to_s), match_ids
  end

  test "total is the whole narrowed match set across _count and _offset" do
    rows = 5.times.map { |i| audit_row!("Patient", "5", at: @base_time + i.minutes) }
    audit_row!("Encounter", "5")
    audit_row!("Patient", "6")
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent",
      params: { patient: "5", _sort: "-date", _count: "2", _offset: "1" }, headers: @headers

    assert_response :ok
    assert_equal 5, bundle["total"]
    assert_equal [ rows[3].id, rows[2].id ].map(&:to_s), match_ids
  end

  test "_count=0 with ?patient= gives the narrowed total and no entries" do
    3.times { |i| audit_row!("Patient", "5", at: @base_time + i.minutes) }
    audit_row!("Patient", "6")
    token!("system/*.read")

    get "/lakeraven-ehr/AuditEvent", params: { patient: "5", _count: "0" }, headers: @headers

    assert_response :ok
    assert_equal 3, bundle["total"]
    assert_empty bundle.fetch("entry", [])
  end

  test "a patient-bound token's total counts only its own rows" do
    2.times { |i| audit_row!("Patient", "5", at: @base_time + i.minutes) }
    audit_row!("Encounter", "5")
    audit_row!("Patient", "6")
    token!("patient/*.read", resource_owner_id: 5)

    get "/lakeraven-ehr/AuditEvent", params: { patient: "5", _count: "1" }, headers: @headers

    assert_response :ok
    assert_equal 2, bundle["total"]
    assert_equal 1, match_ids.length
  end

  private

  def token!(scopes, resource_owner_id: nil)
    app = Doorkeeper::Application.create!(
      name: "client-#{SecureRandom.hex(4)}", redirect_uri: "https://example.test/cb",
      scopes: scopes, confidential: true
    )
    token = Doorkeeper::AccessToken.create!(
      application: app, scopes: scopes, expires_in: 3600, resource_owner_id: resource_owner_id
    )
    @headers = { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
  end

  def audit_row!(type, identifier, at: @base_time)
    Lakeraven::EHR::AuditEvent.create!(
      event_type: "rest", action: "R", outcome: "0",
      entity_type: type, entity_identifier: identifier,
      agent_who_type: "Application", agent_who_identifier: "synthetic-client",
      created_at: at
    )
  end

  def bundle
    @bundle ||= JSON.parse(response.body)
  end

  def match_ids
    bundle.fetch("entry", []).select { |e| e.dig("search", "mode") == "match" }.map { |e| e.dig("resource", "id") }
  end
end
