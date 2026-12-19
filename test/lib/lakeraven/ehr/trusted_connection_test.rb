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

      test "the exclude is called with a request object that answers like a real cleartext request" do
        config = exempting { |request| !request.ssl? && request.host == "ehr.example.org" && request.path == "/lakeraven-ehr/metadata" }

        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config)
      end

      test "an exclude that raises is reported, not raised" do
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

      test "an exclude that raises a non-StandardError is reported, not raised" do
        assert_exempt_without_raising(exempting { |_request| raise NotImplementedError, "synthetic exclude failure" })
      end

      test "an exclude that recurses without end is reported, not raised" do
        recurse = ->(request) { recurse.call(request) }

        assert_exempt_without_raising config_with(redirect: { exclude: recurse })
      end

      # probe coverage: every host route, its verb, and request variations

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

      test "a host-written /up block is reported even though no probe can tell it from HEALTH_CHECK_EXCLUDE" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(exempting { |request| request.path == "/up" })
      end

      test "a copy of HEALTH_CHECK_EXCLUDE is not HEALTH_CHECK_EXCLUDE and is reported" do
        assert_equal [ :cleartext_path_exempt ], TrustedConnection.findings(config_with(redirect: { exclude: health_check_exclude.dup }))
      end

      # assume_ssl delegates cleartext refusal to the load balancer

      test "assume_ssl true delegates cleartext refusal to the load balancer" do
        assert_equal [ :cleartext_refusal_at_load_balancer ],
          TrustedConnection.delegated(shipped_production_config(assume_ssl: true))
      end

      test "assume_ssl false or nil delegates nothing" do
        assert_equal [], TrustedConnection.delegated(shipped_production_config(assume_ssl: false))
        assert_equal [], TrustedConnection.delegated(shipped_production_config(assume_ssl: nil))
      end

      test "a truthy assume_ssl that is not true still delegates, as Rails installs AssumeSSL on any truthy value" do
        [ "true", 1 ].each do |value|
          assert_equal [ :cleartext_refusal_at_load_balancer ],
            TrustedConnection.delegated(shipped_production_config(assume_ssl: value)), "for assume_ssl #{value.inspect}"
        end
      end

      test "ActionDispatch::AssumeSSL in the middleware delegates even with assume_ssl off" do
        stack = [ Rack::Head, ActionDispatch::AssumeSSL ]

        [ false, nil ].each do |value|
          assert_equal [ :cleartext_refusal_at_load_balancer ],
            TrustedConnection.delegated(shipped_production_config(assume_ssl: value), middleware: stack), "for assume_ssl #{value.inspect}"
        end
      end

      test "a middleware stack without ActionDispatch::AssumeSSL and assume_ssl off delegates nothing" do
        assert_equal [], TrustedConnection.delegated(shipped_production_config, middleware: [ Rack::Head, ActionDispatch::SSL ])
      end

      test "an assume_ssl accessor that raises delegates, not raised" do
        config = Class.new do
          def assume_ssl = raise(ArgumentError, "synthetic assume_ssl failure")
        end.new

        delegated = nil
        assert_nothing_raised { delegated = TrustedConnection.delegated(config) }
        assert_equal [ :cleartext_refusal_at_load_balancer ], delegated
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
    end
  end
end
