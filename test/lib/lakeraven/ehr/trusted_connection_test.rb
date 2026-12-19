# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class TrustedConnectionTest < ActiveSupport::TestCase
      StandInConfig = Struct.new(:force_ssl, :ssl_options)

      UP_ONLY = ->(request) { request.path == "/up" }

      def shipped_production_config
        StandInConfig.new(true, { redirect: { exclude: UP_ONLY } })
      end

      def config_with(force_ssl: true, **ssl_options)
        StandInConfig.new(force_ssl, ssl_options)
      end

      def exempting(&predicate)
        config_with(redirect: { exclude: predicate })
      end

      test "the shipped production shape refuses cleartext" do
        assert_equal [], TrustedConnection.findings(shipped_production_config)
      end

      test "a missing hsts key is the Rails default and is fine" do
        assert_equal [], TrustedConnection.findings(config_with(redirect: { exclude: UP_ONLY }))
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
        assert_nothing_raised { findings = TrustedConnection.findings(StandInConfig.new(true, nil)) }
        assert_equal [], findings
      end

      test "ssl_options that is not a hash does not raise" do
        assert_nothing_raised { TrustedConnection.findings(StandInConfig.new(true, "synthetic")) }
        assert_nothing_raised { TrustedConnection.findings(StandInConfig.new(true, [ :hsts ])) }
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
    end
  end
end
