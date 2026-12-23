# frozen_string_literal: true

require "test_helper"

# The middleware refuses only over-limit queries; anything else reaches the app (#1374).
class RefuseOversizedQueryTest < ActiveSupport::TestCase
  APP_RESPONSE = [ 200, { "content-type" => "text/plain" }, [ "app" ] ].freeze
  SEPARATOR_OVERFLOW = 4096

  setup do
    assert defined?(Lakeraven::EHR::RefuseOversizedQuery),
           "Lakeraven::EHR::RefuseOversizedQuery must be defined (loaded via engine initializer)"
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

  test "the warning names the request id and never the query" do
    query = "secret=#{'x' * Rack::Utils.default_query_parser.bytesize_limit}"
    env = env_for(query).merge("action_dispatch.request_id" => "req-1374")
    log = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(log)
    begin
      @middleware.call(env)
    ensure
      Rails.logger = original
    end

    assert_includes log.string, "request_id=req-1374"
    assert_includes log.string, "GET /lakeraven-ehr/Patient"
    refute_includes log.string, "secret"
  end

  test "the guard sits after RemoteIp and before the request logger" do
    names = Rails.application.middleware.map(&:name)
    guard = names.index("Lakeraven::EHR::RefuseOversizedQuery")

    assert_equal names.index("ActionDispatch::RemoteIp") + 1, guard
    assert_operator guard, :<, names.index("Rails::Rack::Logger")
  end

  private

  def env_for(query)
    Rack::MockRequest.env_for("/lakeraven-ehr/Patient", "QUERY_STRING" => query)
  end

  def assert_refused(response)
    status, headers, body = response

    assert_equal 400, status
    assert_equal "application/fhir+json", headers["content-type"]
    outcome = JSON.parse(body.join)
    assert_equal "OperationOutcome", outcome["resourceType"]
    assert_equal Lakeraven::EHR::RefuseOversizedQuery::MESSAGE, outcome.dig("issue", 0, "diagnostics")
    assert_empty @seen, "an over-limit query must not reach the app"
  end
end
