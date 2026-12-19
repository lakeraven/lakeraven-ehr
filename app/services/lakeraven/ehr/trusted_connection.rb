# frozen_string_literal: true

module Lakeraven
  module EHR
    # ONC §170.315(d)(9) trusted connection (#359). TLS terminates at the
    # load balancer; the app's part is to refuse cleartext and send HSTS.
    # findings reads a Rails config (force_ssl, ssl_options) the way
    # ActionDispatch::SSL does and returns a symbol per problem. Anything it
    # cannot read counts as a problem.
    module TrustedConnection
      class Untrusted < StandardError; end

      # The hstspreload.org minimum.
      HSTS_MIN_EXPIRES = 365.days

      PROBE_HOST = "ehr.example.org"

      # The health check carries no PHI; it is the one path an exclude may exempt.
      HEALTH_CHECK_PATH = "/up"

      # Fills every dynamic and glob segment of a route path.
      PROBE_SEGMENT = "1"

      # An exclude that raises any of these counts as exempting the request.
      # NotImplementedError is a ScriptError; a runaway exclude raises SystemStackError.
      PROBE_ERRORS = [ StandardError, ScriptError, SystemStackError ].freeze

      # Probed whatever the host routes, so these families are covered even
      # when route enumeration misses them.
      FLOOR_PROBES = [
        # UI sign-in: credentials and the session cookie cross here.
        %w[GET /lakeraven-ehr/login],
        %w[POST /lakeraven-ehr/login],
        %w[GET /lakeraven-ehr/dashboard],
        # FHIR API: drawn at the engine root.
        %w[GET /lakeraven-ehr/metadata],
        %w[GET /lakeraven-ehr/Patient/1],
        # Bulk export: kickoff, status and the ndjson download carry the record.
        %w[POST /lakeraven-ehr/exports],
        %w[GET /lakeraven-ehr/exports/00000000-0000-0000-0000-000000000000],
        %w[GET /lakeraven-ehr/exports/00000000-0000-0000-0000-000000000000/files/Patient.ndjson],
        # SMART on FHIR: the token endpoint returns bearer tokens.
        %w[POST /lakeraven-ehr/oauth/token]
      ].freeze

      # Each probe is made once as a bare request and once per variation.
      PROBE_VARIATIONS = [
        {},
        { "HTTP_AUTHORIZATION" => "Bearer synthetic-token" },
        { "HTTP_ACCEPT" => "application/fhir+json" },
        { "REMOTE_ADDR" => "10.0.0.2" }
      ].freeze

      # What each delegated obligation asks of the operator.
      OBLIGATIONS = {
        cleartext_refusal_at_load_balancer:
          "assume_ssl is on, so the load balancer must redirect or refuse plain HTTP; " \
          "the app cannot verify this (attach checklist step 5 evidence)"
      }.freeze

      MAX_APP_DEPTH = 8

      module_function

      def findings(config, middleware: nil)
        settings = read_settings(config)
        return [ :config_unreadable ] unless settings

        found = []
        found << :force_ssl_off unless settings[:force_ssl] == true
        found.concat(middleware_findings(settings[:force_ssl], middleware))
        return found << :ssl_options_invalid if settings[:options_invalid]

        found << :hsts_disabled unless hsts_ok?(settings[:hsts])
        found << :secure_cookies_off unless settings[:secure_cookies]
        found.concat(redirect_findings(settings[:redirect], settings[:exclude]))
        found
      rescue *PROBE_ERRORS
        [ :config_unreadable ]
      end

      # Obligations the app cannot verify itself. assume_ssl marks every
      # request https, so ActionDispatch::SSL never redirects and the load
      # balancer must refuse cleartext. Unreadable counts as on.
      def delegated(config)
        config.assume_ssl == true ? [ :cleartext_refusal_at_load_balancer ] : []
      rescue *PROBE_ERRORS
        [ :cleartext_refusal_at_load_balancer ]
      end

      def verify!(config)
        found = findings(config)
        raise Untrusted, "untrusted connection: #{found.join(', ')}" if found.any?

        true
      end

      # nil on any failure to read. An absent key takes ActionDispatch::SSL's
      # keyword default; a present key is used as given.
      def read_settings(config)
        force_ssl = config.force_ssl
        options = config.ssl_options
        options = {} if options.nil?
        return { force_ssl: force_ssl, options_invalid: true } unless options.is_a?(Hash)

        redirect = options.key?(:redirect) ? options[:redirect] : {}
        {
          force_ssl: force_ssl,
          hsts: options[:hsts],
          secure_cookies: options.key?(:secure_cookies) ? options[:secure_cookies] : true,
          redirect: redirect,
          exclude: redirect.is_a?(Hash) ? redirect[:exclude] : nil
        }
      rescue *PROBE_ERRORS
        nil
      end

      def middleware_findings(force_ssl, middleware)
        return [] if middleware.nil? || force_ssl != true

        middleware.include?(ActionDispatch::SSL) ? [] : [ :ssl_middleware_missing ]
      rescue *PROBE_ERRORS
        [ :ssl_middleware_missing ]
      end

      # ActionDispatch::SSL#normalize_hsts_options: false is expires 0,
      # nil and true are the defaults, a hash is merged over the defaults.
      def hsts_ok?(hsts)
        expires =
          case hsts
          when false then 0
          when nil, true then ActionDispatch::SSL.default_hsts_options[:expires]
          else ActionDispatch::SSL.default_hsts_options.merge(hsts)[:expires]
          end
        expires.to_i >= HSTS_MIN_EXPIRES.to_i
      rescue *PROBE_ERRORS
        false
      end

      # ActionDispatch::SSL: @redirect && @redirect[:exclude] || proc { !@redirect }.
      def redirect_findings(redirect, exclude)
        return [ :redirect_disabled ] unless redirect.is_a?(Hash)
        return [] unless exclude
        return [ :cleartext_path_exempt ] unless exclude.respond_to?(:call)

        exempts_any?(exclude) ? [ :cleartext_path_exempt ] : []
      end

      def exempts_any?(exclude)
        probes.each do |verb, path|
          next if path == HEALTH_CHECK_PATH

          PROBE_VARIATIONS.each do |headers|
            return true if exempt?(exclude, verb, path, headers)
          end
        end
        false
      end

      # Fail closed: an exclude that raises counts as exempting the request.
      def exempt?(exclude, verb, path, headers)
        exclude.call(probe_request(verb, path, headers)) ? true : false
      rescue *PROBE_ERRORS
        true
      end

      def probe_request(verb, path, headers)
        env = Rack::MockRequest.env_for("http://#{PROBE_HOST}#{path}", { method: verb }.merge(headers))
        ActionDispatch::Request.new(env)
      end

      def probes
        (FLOOR_PROBES + route_probes(Rails.application.routes)).uniq
      end

      # Every route of the host app, with mounted engines expanded under their mount path.
      def route_probes(routes, prefix = "", seen = Set.new)
        return [] unless seen.add?(routes)

        routes.routes.flat_map do |route|
          path = join_path(prefix, probe_path(route.path.spec.to_s))
          own = probe_verbs(route.verb).map { |verb| [ verb, path ] }
          mounted = mounted_routes(route.app)
          mounted ? own + route_probes(mounted, path, seen) : own
        end
      end

      # Optional segments are dropped; dynamic and glob segments are filled.
      def probe_path(spec)
        path = spec.dup
        nil while path.gsub!(/\([^()]*\)/, "")
        path.gsub(/[:*]\w+/, PROBE_SEGMENT)
      end

      def join_path(prefix, path)
        "#{prefix}/#{path}".squeeze("/")
      end

      # A literal verb, or each of "GET|POST"; GET when blank or any other matcher.
      def probe_verbs(verb)
        verbs = verb.to_s.split("|").grep(/\A[A-Z]+\z/)
        verbs.empty? ? [ "GET" ] : verbs
      end

      # The route set behind a mount: walk route.app (route endpoints and
      # constraint wrappers) to an engine or a route set.
      def mounted_routes(app)
        MAX_APP_DEPTH.times do
          return app.routes if app.is_a?(Class) && app < Rails::Engine
          return app.routes if app.is_a?(Rails::Engine)
          return app if app.is_a?(ActionDispatch::Routing::RouteSet)
          return nil unless app.respond_to?(:app)

          inner = app.app
          return nil if inner.equal?(app)

          app = inner
        end
        nil
      end
    end
  end
end
