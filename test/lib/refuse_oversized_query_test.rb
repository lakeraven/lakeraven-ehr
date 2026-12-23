# frozen_string_literal: true

require "test_helper"
require "lakeraven/ehr/refuse_oversized_query"

# The middleware refuses only over-limit queries; anything else reaches the app (#1374).
class RefuseOversizedQueryTest < ActiveSupport::TestCase
  APP_RESPONSE = [ 200, { "content-type" => "text/plain" }, [ "app" ] ].freeze
  SEPARATOR_OVERFLOW = 4096

  setup do
    @seen = []
    app = ->(env) { @seen << env[Rack::QUERY_STRING]; APP_RESPONSE }
    @middleware = Lakeraven::EHR::RefuseOversizedQuery.new(app)
  end

  test "a malformed escape passes through to the app unchanged without raising" do
    status, = @middleware.call(env_for("a=%"))

    assert_equal 200, status
    assert_equal [ "a=%" ], @seen
  end

  test "an over-limit query that also holds a malformed escape is refused" do
    query = "a=%#{'&' * SEPARATOR_OVERFLOW}"

    assert_refused @middleware.call(env_for(query))
  end

  test "a query over the byte-size limit is refused" do
    query = "a=#{'x' * Rack::Utils.default_query_parser.bytesize_limit}"

    assert_refused @middleware.call(env_for(query))
  end

  private

  def env_for(query)
    Rack::MockRequest.env_for("/lakeraven-ehr/Patient", "QUERY_STRING" => query)
  end

  def assert_refused(response)
    status, headers, body = response

    assert_equal 400, status
    assert_equal "application/fhir+json", headers["content-type"]
    assert_equal "OperationOutcome", JSON.parse(body.join)["resourceType"]
    assert_empty @seen, "an over-limit query must not reach the app"
  end
end
