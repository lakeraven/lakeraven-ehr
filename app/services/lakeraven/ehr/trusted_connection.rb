# frozen_string_literal: true

module Lakeraven
  module EHR
    # ONC §170.315(d)(9) trusted connection (#359). TLS terminates at the
    # load balancer; the app's part is to refuse cleartext and send HSTS.
    # findings reads a Rails config (force_ssl, ssl_options) and returns a
    # symbol per problem. Anything it cannot read counts as a problem.
    module TrustedConnection
      class Untrusted < StandardError; end

      HSTS_MIN_EXPIRES = 1.year

      PROBE_HOST = "ehr.example.org"

      PROBE_PATHS = [
        # UI sign-in: credentials and the session cookie cross here.
        "/lakeraven-ehr/login",
        "/lakeraven-ehr/dashboard",
        # FHIR API: drawn at the engine root.
        "/lakeraven-ehr/metadata",
        "/lakeraven-ehr/Patient/1",
        # Bulk export: kickoff, status and the ndjson download carry the record.
        "/lakeraven-ehr/exports",
        "/lakeraven-ehr/exports/00000000-0000-0000-0000-000000000000",
        "/lakeraven-ehr/exports/00000000-0000-0000-0000-000000000000/files/Patient.ndjson"
      ].freeze

      module_function

      def findings(config)
        found = []
        found << :force_ssl_off unless config.force_ssl == true

        options = config.ssl_options
        options = {} if options.nil?
        return found << :ssl_options_invalid unless options.is_a?(Hash)

        found << :hsts_disabled unless hsts_ok?(options[:hsts])
        found.concat(redirect_findings(options[:redirect]))
        found
      end

      def verify!(config)
        found = findings(config)
        raise Untrusted, "untrusted connection: #{found.join(', ')}" if found.any?

        true
      end

      # nil and true are the Rails default (two years).
      def hsts_ok?(hsts)
        return true if hsts.nil? || hsts == true
        return false unless hsts.is_a?(Hash)
        return true unless hsts.key?(:expires)

        hsts[:expires].to_i >= HSTS_MIN_EXPIRES.to_i
      rescue StandardError
        false
      end

      def redirect_findings(redirect)
        return [] if redirect.nil?
        return [ :redirect_disabled ] unless redirect.is_a?(Hash)

        exclude = redirect[:exclude]
        return [] if exclude.nil?

        PROBE_PATHS.any? { |path| exempt?(exclude, path) } ? [ :cleartext_path_exempt ] : []
      end

      # Fail closed: an exclude that raises counts as exempting the path.
      def exempt?(exclude, path)
        exclude.call(probe_request(path)) ? true : false
      rescue StandardError
        true
      end

      def probe_request(path)
        ActionDispatch::Request.new(Rack::MockRequest.env_for("http://#{PROBE_HOST}#{path}"))
      end
    end
  end
end
