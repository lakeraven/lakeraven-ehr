# frozen_string_literal: true

require "test_helper"

# FHIR search must refuse over-limit query strings with 400 OperationOutcome (#1374).
class FhirOversizedQueryTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  FHIR_ACCEPT = { "Accept" => "application/fhir+json" }.freeze
  SEPARATOR_OVERFLOW = 4096
  DISTINCT_PARAM_OVERFLOW = 4100

  setup do
    setup_smart_auth
    @fhir_headers = @headers.merge(FHIR_ACCEPT)
  end

  teardown do
    teardown_smart_auth
  end

  [
    { path: "/lakeraven-ehr/Patient", prefix: "name=DOE", route: "/lakeraven-ehr/Patient", secrets: %w[name=DOE] },
    { path: "/lakeraven-ehr/Observation", prefix: "patient=1", route: "/lakeraven-ehr/Observation", secrets: %w[patient=1] }
  ].each do |example|
    test "authenticated #{example[:path]} with #{SEPARATOR_OVERFLOW} extra separators is refused before the controller" do
      query = "#{example[:prefix]}#{'&' * SEPARATOR_OVERFLOW}"
      log = logged_during { get "#{example[:path]}?#{query}", headers: @fhir_headers }

      assert_oversized_refusal!(log, route: example[:route], forbidden: example[:secrets] + %w[&&])
    end
  end

  test "authenticated Patient with #{DISTINCT_PARAM_OVERFLOW} distinct parameters is refused fail closed" do
    query = (0...DISTINCT_PARAM_OVERFLOW).map { |i| "x#{i}=1" }.join("&")
    log = logged_during { get "/lakeraven-ehr/Patient?#{query}", headers: @fhir_headers }

    assert_oversized_refusal!(log, route: "/lakeraven-ehr/Patient", forbidden: %w[x4099 &&])
  end

  test "unauthenticated over-limit query is also refused with 400 OperationOutcome" do
    query = "name=DOE#{'&' * SEPARATOR_OVERFLOW}"
    log = logged_during { get "/lakeraven-ehr/Patient?#{query}", headers: FHIR_ACCEPT }

    assert_oversized_refusal!(log, route: "/lakeraven-ehr/Patient", forbidden: %w[name=DOE &&])
  end

  test "a query under the parameter limit is unaffected" do
    get "/lakeraven-ehr/Patient?name=DOE", headers: @fhir_headers

    refute_equal 400, response.status, "query size alone must not yield 400"
    assert_equal "Bundle", JSON.parse(response.body)["resourceType"]
  end

  private

  def logged_during
    io = StringIO.new
    sink = ActiveSupport::Logger.new(io)
    sink.level = Logger::DEBUG
    Rails.logger.broadcast_to(sink)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(sink)
  end

  def assert_oversized_refusal!(log, route:, forbidden:)
    assert_response :bad_request
    assert_equal "application/fhir+json", response.media_type

    body = JSON.parse(response.body)
    assert_equal "OperationOutcome", body["resourceType"]
    assert_equal "error", body.dig("issue", 0, "severity")
    refute body.key?("entry"), "refused request must not return a Bundle or other resource payload"

    assert_not_includes log, "Processing by", "controller must not run"
    assert_includes log, route
    forbidden.each { |fragment| assert_not_includes log, fragment }
  end
end
