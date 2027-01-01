# frozen_string_literal: true

module Lakeraven
  module EHR
    # A query string over Rack's parameter limit raised mid-search, a 500 after
    # auth (#1374). This runs before the request logger, which would write the
    # whole query, and refuses it with a 400 OperationOutcome on every path.
    # The log and the diagnostics name only the method, path and request id: the
    # query can carry patient identity, and the exception message would echo it.
    class RefuseOversizedQuery
      MESSAGE = "The query string is over the parameter or size limit"
      BODY = {
        resourceType: "OperationOutcome",
        issue: [ { severity: "error", code: "too-costly", diagnostics: MESSAGE } ]
      }.to_json.freeze

      def initialize(app)
        @app = app
      end

      def call(env)
        return @app.call(env) if within_limit?(env[Rack::QUERY_STRING].to_s)

        path = "#{env[Rack::SCRIPT_NAME]}#{env[Rack::PATH_INFO]}"
        Rails.logger.warn("#{MESSAGE}: #{env[Rack::REQUEST_METHOD]} #{path} " \
                          "request_id=#{env['action_dispatch.request_id']}")
        [ 400, { "content-type" => "application/fhir+json" }, [ BODY ] ]
      end

      private

      # Rack checks the byte size and parameter count before unescaping, so a
      # malformed escape only reaches here once the query is within the limits.
      def within_limit?(query)
        Rack::Utils.parse_query(query)
        true
      rescue Rack::QueryParser::QueryLimitError
        false
      rescue Rack::QueryParser::InvalidParameterError
        true
      end
    end
  end
end
