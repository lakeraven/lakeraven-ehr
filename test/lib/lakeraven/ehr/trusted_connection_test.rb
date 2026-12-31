# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class TrustedConnectionTest < ActiveSupport::TestCase
      StandInConfig = Struct.new(:force_ssl, :ssl_options, :assume_ssl, keyword_init: true)

      # A stand-in that also answers config.action_dispatch.default_headers.
      HeaderedConfig = Struct.new(:force_ssl, :ssl_options, :assume_ssl, :action_dispatch, keyword_init: true)
      ActionDispatchStandIn = Struct.new(:default_headers, keyword_init: true)

      def health_check_exclude
        TrustedConnection::HEALTH_CHECK_EXCLUDE
      end

      def shipped_production_config(assume_ssl: false)
        StandInConfig.new(force_ssl: true, ssl_options: { redirect: { exclude: health_check_exclude } }, assume_ssl: assume_ssl)
      end

      def with_default_headers(headers)
        HeaderedConfig.new(
          force_ssl: true,
          ssl_options: { redirect: { exclude: health_check_exclude } },
          assume_ssl: false,
          action_dispatch: ActionDispatchStandIn.new(default_headers: headers)
        )
      end

      def cleartext_request(path)
        ActionDispatch::Request.new(Rack::MockRequest.env_for("http://ehr.example.org#{path}"))
      end

      def config_with(force_ssl: true, assume_ssl: false, **ssl_options)
        StandInConfig.new(force_ssl: force_ssl, ssl_options: ssl_options, assume_ssl: assume_ssl)
      end

      def exempting(&predicate)
        config_with(redirect: { exclude: predicate })
      end

      # A middleware stack entry as ActionDispatch::MiddlewareStack builds it.
      def entry(klass, *args)
        ActionDispatch::MiddlewareStack::Middleware.new(klass, args, nil)
      end

      # The options railties passes to `use ActionDispatch::SSL` in the dummy
      # production boot: **config.ssl_options plus the redirect status.
      def shipped_ssl_entry_options
        { redirect: { exclude: health_check_exclude }, ssl_default_redirect_status: 308 }
      end

      def ssl_entry(options = shipped_ssl_entry_options)
        entry(ActionDispatch::SSL, options)
      end

      # The dummy production stack starts [AssumeSSL, SSL(...), Rack::Sendfile, ...].
      def production_stack(ssl = ssl_entry)
        [ entry(ActionDispatch::AssumeSSL), ssl, entry(Rack::Sendfile), entry(ActionDispatch::Executor) ]
      end

      def stack_findings(stack, config: shipped_production_config)
        TrustedConnection.findings(config, middleware: stack)
      end

      test "the shipped production shape refuses cleartext" do
        assert_equal [], TrustedConnection.findings(shipped_production_config)
      end

      test "a missing hsts key is the Rails default and is fine" do
        assert_equal [], TrustedConnection.findings(config_with(redirect: { exclude: health_check_exclude }))
        assert_equal [], TrustedConnection.findings(config_with)
      end

      test "an hsts expiry of at least a year is fine" do
        assert_equal [], TrustedConnection.findings(config_with(hsts: { expires: 1.year }))
        assert_equal [], TrustedConnection.findings(config_with(hsts: { expires: 2.years, subdomains: true }))
        assert_equal [], TrustedConnection.findings(config_with(hsts: { subdomains: true }))
      end

      test "force_ssl false is reported" do
        assert_equal [ :force_ssl_off ], TrustedConnection.findings(config_with(force_ssl: false))
      end

      test "force_ssl nil is reported" do
        assert_equal [ :force_ssl_off ], TrustedConnection.findings(config_with(force_ssl: nil))
      end

      test "force_ssl the string true is not exactly true and is reported" do
        assert_equal [ :force_ssl_off ], TrustedConnection.findings(config_with(force_ssl: "true"))
      end

      test "hsts false is reported" do
        assert_equal [ :hsts_disabled ], TrustedConnection.findings(config_with(hsts: false))
      end

      test "hsts expiring in under a year is reported" do
        assert_equal [ :hsts_disabled ], TrustedConnection.findings(config_with(hsts: { expires: 6.months }))
      end

      test "hsts expires 0 is reported" do
        assert_equal [ :hsts_disabled ], TrustedConnection.findings(config_with(hsts: { expires: 0 }))
      end

      test "redirect false is reported" do
        assert_equal [ :redirect_disabled ], TrustedConnection.findings(config_with(redirect: false))
      end

      test "an exclude that exempts the sign-in page is reported" do
        config = exempting { |request| request.path.start_with?("/lakeraven-ehr/login") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts a FHIR read is reported" do
        config = exempting { |request| request.path.start_with?("/lakeraven-ehr/Patient") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts the FHIR capability statement is reported" do
        config = exempting { |request| request.path == "/lakeraven-ehr/metadata" }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts bulk export downloads is reported" do
        config = exempting { |request| request.path.end_with?(".ndjson") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "a foreign exclude that matches only a real cleartext request is reported whatever it does" do
        config = exempting { |request| !request.ssl? && request.host == "ehr.example.org" && request.path == "/lakeraven-ehr/metadata" }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "a foreign exclude that would raise if called is reported without raising" do
        config = exempting { |_request| raise ArgumentError, "synthetic exclude failure" }

        findings = nil
        assert_nothing_raised { findings = TrustedConnection.findings(config) }
        assert_equal [ :cleartext_path_exempt ], findings
      end

      test "several problems are all reported" do
        config = config_with(
          hsts: { expires: 1.day },
          redirect: { exclude: ->(request) { request.path.start_with?("/lakeraven-ehr/") } }
        )

        assert_equal %i[cleartext_path_exempt hsts_disabled].sort, TrustedConnection.findings(config).sort
      end

      test "force_ssl off together with a disabled redirect reports both" do
        findings = TrustedConnection.findings(config_with(force_ssl: false, redirect: false))

        assert_includes findings, :force_ssl_off
        assert_includes findings, :redirect_disabled
      end

      test "nil ssl_options is treated as empty" do
        findings = nil
        assert_nothing_raised { findings = TrustedConnection.findings(StandInConfig.new(force_ssl: true, ssl_options: nil)) }
        assert_equal [], findings
      end

      test "ssl_options that is not a hash is reported as invalid, not raised" do
        [ "synthetic", [ :hsts ] ].each do |options|
          findings = nil
          assert_nothing_raised { findings = TrustedConnection.findings(StandInConfig.new(force_ssl: true, ssl_options: options)) }
          assert_includes findings, :ssl_options_invalid, "for ssl_options #{options.inspect}"
        end
      end

      test "verify! returns true when there are no findings" do
        assert_equal true, TrustedConnection.verify!(shipped_production_config)
      end

      test "Untrusted is a StandardError" do
        assert_operator TrustedConnection::Untrusted, :<, StandardError
      end

      test "verify! raises Untrusted naming every finding" do
        config = config_with(force_ssl: false, redirect: false)

        error = assert_raises(TrustedConnection::Untrusted) { TrustedConnection.verify!(config) }
        assert_includes error.message, "force_ssl_off"
        assert_includes error.message, "redirect_disabled"
      end

      def assert_unreadable(config)
        findings = nil
        assert_nothing_raised { findings = TrustedConnection.findings(config) }
        assert_kind_of Array, findings
        assert_includes findings, :config_unreadable
      end

      def assert_exempt_without_raising(config)
        findings = nil
        assert_nothing_raised { findings = TrustedConnection.findings(config) }
        assert_equal [ :cleartext_path_exempt ], findings
      end

      # redirect

      test "an explicit nil redirect disables the redirect and is reported" do
        assert_equal [ :redirect_disabled ], TrustedConnection.findings(config_with(redirect: nil))
      end

      test "an exclude of false is no exclude and is fine" do
        assert_equal [], TrustedConnection.findings(config_with(redirect: { exclude: false }))
      end

      test "an exclude of nil is no exclude and is fine" do
        assert_equal [], TrustedConnection.findings(config_with(redirect: { exclude: nil }))
      end

      test "a truthy exclude that is not callable is reported" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config_with(redirect: { exclude: "yes" }))
      end

      # secure cookies

      test "secure_cookies false is reported" do
        assert_equal [ :secure_cookies_off ], TrustedConnection.findings(config_with(secure_cookies: false))
      end

      test "secure_cookies true is fine" do
        assert_equal [], TrustedConnection.findings(config_with(secure_cookies: true))
      end

      # hsts minimum

      test "an hsts expiry of exactly 365 days is fine" do
        assert_equal [], TrustedConnection.findings(config_with(hsts: { expires: 365.days }))
        assert_equal [], TrustedConnection.findings(config_with(hsts: { expires: 31_536_000 }))
      end

      test "an hsts expiry of 364 days is reported" do
        assert_equal [ :hsts_disabled ], TrustedConnection.findings(config_with(hsts: { expires: 364.days }))
      end

      # unreadable config fails closed

      test "a nil config is unreadable, not raised" do
        assert_unreadable nil
      end

      test "a config without the expected accessors is unreadable, not raised" do
        assert_unreadable Object.new
      end

      test "a config whose ssl_options accessor raises is unreadable, not raised" do
        config = Class.new do
          def force_ssl = true
          def assume_ssl = false
          def ssl_options = raise(ArgumentError, "synthetic ssl_options failure")
        end.new

        assert_unreadable config
      end

      test "ssl_options whose default proc raises are unreadable, not raised" do
        options = Hash.new { |_hash, key| raise KeyError, "synthetic missing #{key}" }

        assert_unreadable StandInConfig.new(force_ssl: true, ssl_options: options)
      end

      test "a foreign exclude that would raise a non-StandardError if called is reported without raising" do
        assert_exempt_without_raising(exempting { |_request| raise NotImplementedError, "synthetic exclude failure" })
      end

      test "a foreign exclude that would recurse without end if called is reported without raising" do
        recurse = ->(request) { recurse.call(request) }

        assert_exempt_without_raising config_with(redirect: { exclude: recurse })
      end

      # a foreign exclude is reported whatever route, verb or request it would exempt

      test "an exclude that exempts POST requests is reported" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(exempting(&:post?))
      end

      test "an exclude that exempts the SMART OAuth endpoints is reported" do
        config = exempting { |request| request.path.start_with?("/lakeraven-ehr/oauth") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts the registration pages is reported" do
        config = exempting { |request| request.path.include?("/registration/") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts the host-root patient chart is reported" do
        config = exempting { |request| request.path.start_with?("/patients") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts FHIR content negotiation is reported" do
        config = exempting { |request| request.get_header("HTTP_ACCEPT").to_s.include?("fhir") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts bearer-authenticated requests is reported" do
        config = exempting { |request| request.authorization.present? }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts private-network clients is reported" do
        config = exempting { |request| request.remote_ip.start_with?("10.") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that exempts json-suffixed paths is reported" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config_with(redirect: { exclude: ->(r) { r.path.end_with?(".json") } }))
      end

      test "an exclude that exempts bearer-authenticated FHIR requests is reported" do
        exclude = ->(r) { r.authorization.present? && r.get_header("HTTP_ACCEPT").to_s.include?("fhir") }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config_with(redirect: { exclude: exclude }))
      end

      # only the engine's own health check exclude is accepted

      test "HEALTH_CHECK_EXCLUDE is frozen" do
        assert_predicate health_check_exclude, :frozen?
      end

      test "HEALTH_CHECK_EXCLUDE exempts a request to /up" do
        assert_equal true, health_check_exclude.call(cleartext_request("/up"))
      end

      test "HEALTH_CHECK_EXCLUDE exempts nothing but /up" do
        %w[/lakeraven-ehr/login /lakeraven-ehr/Patient/1.json /up.json /upload /lakeraven-ehr/up].each do |path|
          assert_equal false, health_check_exclude.call(cleartext_request(path)), "expected #{path} not to be exempt"
        end
      end

      test "a host-written /up lambda is reported: identity, not behaviour, is what is accepted" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config_with(redirect: { exclude: ->(r) { r.path == "/up" } }))
      end

      test "a host-written /up block is reported though it behaves exactly like HEALTH_CHECK_EXCLUDE" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(exempting { |request| request.path == "/up" })
      end

      test "a copy of HEALTH_CHECK_EXCLUDE is not HEALTH_CHECK_EXCLUDE and is reported" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config_with(redirect: { exclude: health_check_exclude.dup }))
      end

      # delegated obligations follow where AssumeSSL sits relative to SSL

      DELEGATED_OBLIGATIONS = %i[cleartext_refusal_at_load_balancer forwarded_proto_set_by_load_balancer].freeze

      def delegated_without_raising(config, **options)
        delegated = nil
        assert_nothing_raised { delegated = TrustedConnection.delegated(config, **options) }
        delegated
      end

      def assert_undetermined(config, message = nil, **options)
        delegated = delegated_without_raising(config, **options)

        assert_equal [ :could_not_determine ], delegated, message
        DELEGATED_OBLIGATIONS.each do |obligation|
          refute_includes delegated, obligation, message
        end
      end

      # A middleware object that cannot be enumerated.
      def raising_middleware
        Class.new do
          include Enumerable

          def each = raise(ArgumentError, "synthetic middleware failure")
          def to_a = raise(ArgumentError, "synthetic middleware failure")
        end.new
      end

      test "assume_ssl true without a middleware stack could not be determined" do
        assert_undetermined shipped_production_config(assume_ssl: true)
        assert_undetermined shipped_production_config(assume_ssl: true), middleware: nil
      end

      test "assume_ssl false or nil without a middleware stack could not be determined" do
        [ false, nil ].each do |value|
          assert_undetermined shipped_production_config(assume_ssl: value), "for assume_ssl #{value.inspect}"
        end
      end

      test "assume_ssl false or nil with a stack of one SSL and no AssumeSSL delegates setting the forwarded proto" do
        [ false, nil ].each do |value|
          assert_equal [ :forwarded_proto_set_by_load_balancer ],
            TrustedConnection.delegated(shipped_production_config(assume_ssl: value), middleware: [ ssl_entry, entry(Rack::Sendfile) ]),
            "for assume_ssl #{value.inspect}"
        end
      end

      test "the forwarded proto obligation names the load balancer and X-Forwarded-Proto" do
        text = TrustedConnection::OBLIGATIONS.fetch(:forwarded_proto_set_by_load_balancer)

        assert_includes text, "load balancer"
        assert_includes text, "X-Forwarded-Proto"
      end

      test "the forwarded proto obligation names X-Forwarded-Scheme beside X-Forwarded-Proto and X-Forwarded-Ssl" do
        text = TrustedConnection::OBLIGATIONS.fetch(:forwarded_proto_set_by_load_balancer)

        assert_includes text, "X-Forwarded-Proto"
        assert_includes text, "X-Forwarded-Ssl"
        assert_includes text, "X-Forwarded-Scheme"
      end

      test "could_not_determine is not an obligation" do
        refute TrustedConnection::OBLIGATIONS.key?(:could_not_determine), "expected could_not_determine not to be an OBLIGATIONS entry"
      end

      test "a truthy assume_ssl with a stack that has no AssumeSSL delegates the forwarded proto: the stack is what runs" do
        [ true, "true", 1 ].each do |value|
          assert_equal [ :forwarded_proto_set_by_load_balancer ],
            TrustedConnection.delegated(shipped_production_config(assume_ssl: value), middleware: [ Rack::Head, ActionDispatch::SSL ]),
            "for assume_ssl #{value.inspect}"
        end
      end

      test "ActionDispatch::AssumeSSL ahead of SSL in the middleware delegates even with assume_ssl off" do
        stack = [ Rack::Head, ActionDispatch::AssumeSSL, ActionDispatch::SSL ]

        [ false, nil ].each do |value|
          assert_equal [ :cleartext_refusal_at_load_balancer ],
            TrustedConnection.delegated(shipped_production_config(assume_ssl: value), middleware: stack), "for assume_ssl #{value.inspect}"
        end
      end

      test "an ActionDispatch::AssumeSSL stack entry delegates cleartext refusal even with assume_ssl off" do
        assert_equal [ :cleartext_refusal_at_load_balancer ],
          TrustedConnection.delegated(shipped_production_config, middleware: production_stack)
      end

      test "ActionDispatch::AssumeSSL after SSL delegates the forwarded proto, not cleartext refusal" do
        [ true, false ].each do |value|
          assert_equal [ :forwarded_proto_set_by_load_balancer ],
            TrustedConnection.delegated(shipped_production_config(assume_ssl: value), middleware: [ Rack::Head, ActionDispatch::SSL, ActionDispatch::AssumeSSL ]),
            "for assume_ssl #{value.inspect}"
        end
      end

      test "an ActionDispatch::AssumeSSL stack entry after the SSL entry delegates the forwarded proto" do
        stack = [ ssl_entry, entry(ActionDispatch::AssumeSSL), entry(Rack::Sendfile) ]

        assert_equal [ :forwarded_proto_set_by_load_balancer ],
          TrustedConnection.delegated(shipped_production_config(assume_ssl: true), middleware: stack)
      end

      test "a middleware stack without ActionDispatch::AssumeSSL and assume_ssl off delegates the forwarded proto" do
        assert_equal [ :forwarded_proto_set_by_load_balancer ],
          TrustedConnection.delegated(shipped_production_config, middleware: [ Rack::Head, ActionDispatch::SSL ])
      end

      test "a stack of entries without ActionDispatch::AssumeSSL and assume_ssl off delegates the forwarded proto" do
        stack = [ ssl_entry, entry(Rack::Sendfile) ]

        assert_equal [ :forwarded_proto_set_by_load_balancer ],
          TrustedConnection.delegated(shipped_production_config, middleware: stack)
      end

      test "a middleware object that raises on enumeration could not be determined, not raised" do
        [ true, false ].each do |value|
          assert_undetermined shipped_production_config(assume_ssl: value), "for assume_ssl #{value.inspect}", middleware: raising_middleware
        end
      end

      test "a stack without SSL could not be determined" do
        [ [ Rack::Head, ActionDispatch::AssumeSSL ], [ Rack::Head ], [], [ entry(ActionDispatch::AssumeSSL), entry(Rack::Sendfile) ] ].each do |stack|
          assert_undetermined shipped_production_config(assume_ssl: true), "for stack #{stack.inspect}", middleware: stack
        end
      end

      test "a stack with more than one SSL could not be determined" do
        [
          [ ActionDispatch::AssumeSSL, ActionDispatch::SSL, ActionDispatch::SSL ],
          [ ActionDispatch::SSL, ActionDispatch::SSL ],
          [ entry(ActionDispatch::AssumeSSL), ssl_entry, ssl_entry, entry(Rack::Sendfile) ]
        ].each do |stack|
          assert_undetermined shipped_production_config, "for stack #{stack.inspect}", middleware: stack
        end
      end

      test "a stack with more than one AssumeSSL could not be determined" do
        [
          [ ActionDispatch::AssumeSSL, ActionDispatch::AssumeSSL, ActionDispatch::SSL ],
          [ ActionDispatch::AssumeSSL, ActionDispatch::SSL, ActionDispatch::AssumeSSL ],
          [ entry(ActionDispatch::AssumeSSL), ssl_entry, entry(ActionDispatch::AssumeSSL) ]
        ].each do |stack|
          assert_undetermined shipped_production_config, "for stack #{stack.inspect}", middleware: stack
        end
      end

      test "an assume_ssl accessor that raises is not raised and could not be determined without a stack" do
        config = Class.new do
          def assume_ssl = raise(ArgumentError, "synthetic assume_ssl failure")
        end.new

        assert_undetermined config
      end

      test "an assume_ssl accessor that raises is irrelevant when the stack is readable" do
        config = Class.new do
          def assume_ssl = raise(ArgumentError, "synthetic assume_ssl failure")
        end.new

        assert_equal [ :forwarded_proto_set_by_load_balancer ], delegated_without_raising(config, middleware: [ Rack::Head, ActionDispatch::SSL ])
        assert_equal [ :cleartext_refusal_at_load_balancer ], delegated_without_raising(config, middleware: production_stack)
      end

      # a default Strict-Transport-Security header replaces the app's HSTS

      test "a default Strict-Transport-Security header is reported" do
        assert_equal [ :hsts_overridden ], TrustedConnection.findings(with_default_headers("Strict-Transport-Security" => "max-age=0"))
      end

      test "a default Strict-Transport-Security header is reported whatever the case of the key" do
        %w[strict-transport-security STRICT-TRANSPORT-SECURITY Strict-transport-security].each do |key|
          assert_equal [ :hsts_overridden ], TrustedConnection.findings(with_default_headers(key => "max-age=31536000")), "for key #{key}"
        end
      end

      test "default headers without Strict-Transport-Security are fine" do
        assert_equal [], TrustedConnection.findings(with_default_headers("X-Frame-Options" => "SAMEORIGIN"))
      end

      test "the host app's own default headers are fine" do
        config = HeaderedConfig.new(
          force_ssl: true,
          ssl_options: { redirect: { exclude: health_check_exclude } },
          action_dispatch: Rails.application.config.action_dispatch
        )

        assert_equal [], TrustedConnection.findings(config)
      end

      test "a config without action_dispatch has no HSTS override" do
        refute_respond_to shipped_production_config, :action_dispatch
        refute_includes TrustedConnection.findings(shipped_production_config), :hsts_overridden
      end

      test "default headers that raise are unreadable, not raised" do
        action_dispatch = Class.new do
          def default_headers = raise(ArgumentError, "synthetic default_headers failure")
        end.new

        assert_unreadable HeaderedConfig.new(
          force_ssl: true,
          ssl_options: { redirect: { exclude: health_check_exclude } },
          action_dispatch: action_dispatch
        )
      end

      test "findings does not report assume_ssl" do
        assert_equal [], TrustedConnection.findings(shipped_production_config(assume_ssl: true))
      end

      # middleware

      test "force_ssl without ActionDispatch::SSL in the middleware is reported" do
        findings = TrustedConnection.findings(shipped_production_config, middleware: [ Rack::Head ])

        assert_equal [ :ssl_middleware_missing ], findings
      end

      test "force_ssl with ActionDispatch::SSL in the middleware is fine" do
        findings = TrustedConnection.findings(shipped_production_config, middleware: [ Rack::Head, ActionDispatch::SSL ])

        assert_equal [], findings
      end

      test "the host app's own middleware stack is accepted and checked" do
        refute_includes Rails.application.middleware, ActionDispatch::SSL, "the test environment is booted without force_ssl"

        findings = TrustedConnection.findings(shipped_production_config, middleware: Rails.application.middleware)

        assert_equal [ :ssl_middleware_missing ], findings
      end

      # middleware stack entries: the options the running ActionDispatch::SSL was built with

      test "the host app's real stack is made of entries with klass and args and has no SSL entry" do
        stack = Rails.application.middleware

        assert stack.all? { |middleware| middleware.respond_to?(:klass) && middleware.respond_to?(:args) },
          "expected every entry of the real stack to answer klass and args"
        assert_equal [ :ssl_middleware_missing ], stack_findings(stack)
      end

      test "the shipped production stack, SSL built with HEALTH_CHECK_EXCLUDE, is fine" do
        assert_equal [], stack_findings(production_stack)
      end

      test "a shipped SSL entry ahead of the host app's real stack is fine" do
        assert_equal [], stack_findings([ ssl_entry ] + Rails.application.middleware.to_a)
      end

      test "a stack of entries with no SSL entry is reported missing" do
        stack = [ entry(ActionDispatch::AssumeSSL), entry(Rack::Sendfile), entry(ActionDispatch::Executor) ]

        assert_equal [ :ssl_middleware_missing ], stack_findings(stack)
      end

      test "more than one SSL entry is reported ambiguous" do
        stack = [ entry(ActionDispatch::AssumeSSL), ssl_entry, ssl_entry, entry(Rack::Sendfile) ]

        assert_includes stack_findings(stack), :ssl_middleware_ambiguous
        refute_includes stack_findings(stack), :ssl_middleware_missing
      end

      test "an SSL entry built with redirect false is reported though ssl_options is the shipped shape" do
        assert_equal [ :redirect_disabled ], stack_findings(production_stack(ssl_entry(redirect: false)))
      end

      test "an SSL entry built with hsts false is reported though ssl_options is the shipped shape" do
        options = shipped_ssl_entry_options.merge(hsts: false)

        assert_equal [ :hsts_disabled ], stack_findings(production_stack(ssl_entry(options)))
      end

      test "an SSL entry built with secure_cookies false is reported though ssl_options is the shipped shape" do
        options = shipped_ssl_entry_options.merge(secure_cookies: false)

        assert_equal [ :secure_cookies_off ], stack_findings(production_stack(ssl_entry(options)))
      end

      test "an SSL entry built with a host-written exclude is reported though ssl_options is the shipped shape" do
        options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

        assert_equal [ :cleartext_path_exempt ], stack_findings(production_stack(ssl_entry(options)))
      end

      test "an SSL entry built with no options keeps the defaults and is fine" do
        assert_equal [], stack_findings(production_stack(ssl_entry({})))
      end

      test "an SSL entry whose options are not a hash is reported invalid" do
        [ entry(ActionDispatch::SSL), entry(ActionDispatch::SSL, "synthetic"), entry(ActionDispatch::SSL, [ :hsts ]) ].each do |ssl|
          findings = nil
          assert_nothing_raised { findings = stack_findings(production_stack(ssl)) }
          assert_includes findings, :ssl_options_invalid, "for args #{ssl.args.inspect}"
        end
      end

      test "a config finding is still reported when the SSL entry is the shipped shape" do
        assert_equal [ :redirect_disabled ], stack_findings(production_stack, config: config_with(redirect: false))
      end

      test "config and SSL entry findings are reported as their union" do
        findings = stack_findings(production_stack(ssl_entry(redirect: false)), config: config_with(hsts: false))

        assert_equal %i[hsts_disabled redirect_disabled], findings.sort
      end

      test "a finding in both config and the SSL entry is reported once" do
        findings = stack_findings(production_stack(ssl_entry(redirect: false)), config: config_with(redirect: false))

        assert_equal [ :redirect_disabled ], findings
      end

      test "an SSL entry after AssumeSSL and HostAuthorization is fine" do
        stack = [ entry(ActionDispatch::HostAuthorization), entry(ActionDispatch::AssumeSSL), ssl_entry, entry(Rack::Sendfile) ]

        assert_equal [], stack_findings(stack)
      end

      test "an SSL entry first in the stack is fine" do
        assert_equal [], stack_findings([ ssl_entry, entry(Rack::Sendfile) ])
      end

      test "a middleware ahead of the SSL entry is reported" do
        [ Rack::Sendfile, ActionDispatch::Static, Rack::Head ].each do |ahead|
          stack = [ entry(ActionDispatch::AssumeSSL), entry(ahead), ssl_entry, entry(ActionDispatch::Executor) ]

          assert_equal [ :ssl_middleware_not_first ], stack_findings(stack), "for #{ahead} ahead of SSL"
        end
      end

      test "a host responder inserted ahead of the SSL entry is reported" do
        responder = Class.new do
          def initialize(app) = @app = app
          def call(_env) = [ 200, {}, [ "synthetic cleartext" ] ]
        end

        assert_equal [ :ssl_middleware_not_first ], stack_findings([ entry(responder), ssl_entry ])
      end

      test "any entry that answers klass and args is read, not only MiddlewareStack entries" do
        stand_in = Struct.new(:klass, :args)
        stack = [ stand_in.new(ActionDispatch::AssumeSSL, []), stand_in.new(ActionDispatch::SSL, [ { redirect: false } ]) ]

        assert_equal [ :redirect_disabled ], stack_findings(stack)
      end
    end
  end
end
