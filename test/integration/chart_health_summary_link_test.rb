# frozen_string_literal: true

require "test_helper"

# #1339: the chart links to the patient's RPMS health summary for a token that
# may read DocumentReference, the same check the health summary page makes.
# Sign-on grants no DocumentReference scope here, so these tokens add it
# themselves.
class ChartHealthSummaryLinkTest < ActionDispatch::IntegrationTest
  include IhsFeatureAvailabilityTestHelper

  CHART_OPTION = [ "CIAV VUECENTRIC" ].freeze
  HEALTH_SUMMARY_HREF = "/lakeraven-ehr/patients/1/health_summary"

  teardown do
    teardown_restricted_backend
    Doorkeeper::AccessToken.delete_all
    Doorkeeper::Application.delete_all
  end

  test "the chart links to the patient's health summary for a token with DocumentReference read" do
    get "/lakeraven-ehr/patients/1", headers: signed_on_as(%i[orders_enter], extra_scopes: "user/DocumentReference.read")

    assert_response :ok
    path = Lakeraven::EHR::Engine.routes.url_helpers.patient_health_summary_path(dfn: "1")
    assert_equal HEALTH_SUMMARY_HREF, path
    assert_select "a[href='#{path}']", count: 1
  end

  test "the chart offers no health summary link to a token without DocumentReference read" do
    get "/lakeraven-ehr/patients/1", headers: signed_on_as(%i[orders_enter])

    assert_response :ok
    assert_select "a[href='#{HEALTH_SUMMARY_HREF}']", count: 0
    assert_select "a[href^='#{HEALTH_SUMMARY_HREF}']", count: 0
  end

  test "the chart offers no health summary link on a backend without pcc_screens, even with DocumentReference read" do
    headers = signed_on_as(%i[orders_enter], extra_scopes: "user/DocumentReference.read")

    with_restricted_backend(capabilities: Lakeraven::EHR::BackendRegistry::CAPABILITIES.without(:pcc_screens)) do
      refute Lakeraven::EHR::BackendRegistry.current.provides?(:pcc_screens), "guard: the backend withholds pcc_screens"
      get "/lakeraven-ehr/patients/1", headers: headers
    end

    assert_response :ok
    assert_select "a[href='#{HEALTH_SUMMARY_HREF}']", count: 0
    assert_select "a[href^='#{HEALTH_SUMMARY_HREF}']", count: 0
  end

  private

  # A bearer token carrying the scopes sign-on mints for these keys, plus any extra.
  def signed_on_as(keys, extra_scopes: nil)
    scopes = Lakeraven::EHR::SessionScopePolicy.scope_string(security_keys: keys, options: CHART_OPTION)
    scopes = [ scopes, extra_scopes ].compact.join(" ")
    app = Doorkeeper::Application.create!(name: "chart-link", redirect_uri: "https://example.test/callback",
                                          scopes: scopes, confidential: true)
    token = Doorkeeper::AccessToken.create!(application: app, scopes: scopes, expires_in: 3600)
    { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
  end
end
