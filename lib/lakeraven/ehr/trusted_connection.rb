# frozen_string_literal: true

require "active_support/core_ext/integer/time"

module Lakeraven
  module EHR
    # ONC §170.315(d)(9) trusted connection (#359). TLS terminates at the
    # load balancer; the app's part is to refuse cleartext and send HSTS.
    # findings reads a Rails config (force_ssl, ssl_options) the way
    # ActionDispatch::SSL does and returns a symbol per problem. Anything it
    # cannot read counts as a problem.
    #
    # Required at load, outside app/, so host environment config can name
    # HEALTH_CHECK_EXCLUDE before autoloading is set up.
    module TrustedConnection
      class Untrusted < StandardError; end

      # The hstspreload.org minimum.
      HSTS_MIN_EXPIRES = 365.days

      # The only redirect exclude the check accepts, compared by identity: an
      # exclude is code, and no check can bound what other code exempts. The
      # health check carries no PHI. Hosts use it as
      #   config.ssl_options = { redirect: { exclude: Lakeraven::EHR::TrustedConnection::HEALTH_CHECK_EXCLUDE } }
      HEALTH_CHECK_EXCLUDE = ->(request) { request.path == "/up" }.freeze

      # NotImplementedError is a ScriptError; a runaway accessor raises SystemStackError.
      READ_ERRORS = [ StandardError, ScriptError, SystemStackError ].freeze

      HSTS_HEADER = "strict-transport-security"

      # What each delegated obligation asks of the operator.
      OBLIGATIONS = {
        cleartext_refusal_at_load_balancer:
          "assume_ssl is on, so the load balancer must redirect or refuse plain HTTP; " \
          "the app cannot verify this (attach checklist step 5 evidence)"
      }.freeze

      module_function

      def findings(config, middleware: nil)
        settings = read_settings(config)
        return [ :config_unreadable ] unless settings

        found = []
        found << :force_ssl_off unless settings[:force_ssl] == true
        found.concat(middleware_findings(settings[:force_ssl], middleware))
        found.concat(default_header_findings(config))
        return found << :ssl_options_invalid if settings[:options_invalid]

        found << :hsts_disabled unless hsts_ok?(settings[:hsts])
        found << :secure_cookies_off unless settings[:secure_cookies]
        found.concat(redirect_findings(settings[:redirect], settings[:exclude]))
        found
      rescue *READ_ERRORS
        [ :config_unreadable ]
      end

      # Obligations the app cannot verify itself. AssumeSSL marks every
      # request https, so ActionDispatch::SSL never redirects and the load
      # balancer must refuse cleartext. Rails installs AssumeSSL for any
      # truthy assume_ssl. Unreadable counts as on.
      def delegated(config, middleware: nil)
        assumed = config.assume_ssl || middleware&.include?(ActionDispatch::AssumeSSL)
        assumed ? [ :cleartext_refusal_at_load_balancer ] : []
      rescue *READ_ERRORS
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
      rescue *READ_ERRORS
        nil
      end

      def middleware_findings(force_ssl, middleware)
        return [] if middleware.nil? || force_ssl != true

        middleware.include?(ActionDispatch::SSL) ? [] : [ :ssl_middleware_missing ]
      rescue *READ_ERRORS
        [ :ssl_middleware_missing ]
      end

      # A default Strict-Transport-Security header replaces the one
      # ActionDispatch::SSL would send.
      def default_header_findings(config)
        return [] unless config.respond_to?(:action_dispatch)

        headers = config.action_dispatch.default_headers
        return [] if headers.nil?

        headers.keys.any? { |key| key.to_s.casecmp?(HSTS_HEADER) } ? [ :hsts_overridden ] : []
      rescue *READ_ERRORS
        [ :config_unreadable ]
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
      rescue *READ_ERRORS
        false
      end

      # ActionDispatch::SSL: @redirect && @redirect[:exclude] || proc { !@redirect }.
      def redirect_findings(redirect, exclude)
        return [ :redirect_disabled ] unless redirect.is_a?(Hash)
        return [] if !exclude || exclude.equal?(HEALTH_CHECK_EXCLUDE)

        [ :cleartext_path_exempt ]
      end
    end
  end
end
