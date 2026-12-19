# frozen_string_literal: true

require "active_support/core_ext/integer/time"

module Lakeraven
  module EHR
    # ONC §170.315(d)(9) trusted connection (#359). TLS terminates at the
    # load balancer; the app's part is to refuse cleartext and send HSTS.
    # findings reads a Rails config (force_ssl, ssl_options) and the options
    # the running ActionDispatch::SSL was built with, the way
    # ActionDispatch::SSL does, and returns a symbol per problem. Anything it
    # cannot read counts as a problem. delegated reads where AssumeSSL sits
    # relative to SSL in the running stack and returns what the load balancer
    # must do, or UNDETERMINED when the order cannot be read.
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

      # The order options findings are reported in, whichever source found them.
      OPTIONS_FINDINGS = %i[
        config_unreadable ssl_options_invalid hsts_disabled secure_cookies_off redirect_disabled cleartext_path_exempt
      ].freeze

      # What each delegated obligation asks of the operator.
      OBLIGATIONS = {
        cleartext_refusal_at_load_balancer:
          "assume_ssl is on, so the load balancer must redirect or refuse plain HTTP; " \
          "the app cannot verify this (attach checklist step 5 evidence)",
        forwarded_proto_set_by_load_balancer:
          "Rack trusts client-sent X-Forwarded-Proto, X-Forwarded-Scheme, X-Forwarded-Ssl and Forwarded: proto= headers, " \
          "so the load balancer must strip or overwrite them; " \
          "the app cannot verify this (attach checklist step 5 evidence)"
      }.freeze

      # What delegated returns when the stack order cannot be read. Not an
      # obligation: the check task fails on it.
      UNDETERMINED = :could_not_determine

      module_function

      def findings(config, middleware: nil)
        force_ssl = config.force_ssl
        config_options = config.ssl_options

        found = []
        found << :force_ssl_off unless force_ssl == true
        stack_found, entry_options = middleware_findings(force_ssl, middleware)
        found.concat(stack_found)
        found.concat(default_header_findings(config))

        options_found = [ config_options.nil? ? {} : config_options, *entry_options ].flat_map { |options| options_findings(options) }
        found.concat(OPTIONS_FINDINGS & options_found)
        found.uniq
      rescue *READ_ERRORS
        [ :config_unreadable ]
      end

      # Obligations the app cannot verify itself, decided from the running
      # middleware stack, not config.assume_ssl. AssumeSSL ahead of SSL marks
      # every request https, so ActionDispatch::SSL never redirects and the
      # load balancer must refuse cleartext. With AssumeSSL after SSL or
      # absent, Rack takes the scheme from forwarded headers a client can
      # send. A stack whose order cannot be read (none, unreadable, no SSL,
      # more than one SSL or AssumeSSL) is UNDETERMINED, never delegated.
      def delegated(_config, middleware: nil)
        return [ UNDETERMINED ] if middleware.nil?

        items = middleware.to_a
        ssl_at = items.each_index.select { |index| middleware_is?(items[index], ActionDispatch::SSL) }
        assume_at = items.each_index.select { |index| middleware_is?(items[index], ActionDispatch::AssumeSSL) }
        return [ UNDETERMINED ] if ssl_at.size != 1 || assume_at.size > 1

        assume_at.any? && assume_at.first < ssl_at.first ? [ :cleartext_refusal_at_load_balancer ] : [ :forwarded_proto_set_by_load_balancer ]
      rescue *READ_ERRORS
        [ UNDETERMINED ]
      end

      def verify!(config)
        found = findings(config)
        raise Untrusted, "untrusted connection: #{found.join(', ')}" if found.any?

        true
      end

      # One options Hash, as given to ActionDispatch::SSL.new. An absent key
      # takes ActionDispatch::SSL's keyword default; a present key is used as given.
      def options_findings(options)
        return [ :ssl_options_invalid ] unless options.is_a?(Hash)

        redirect = options.key?(:redirect) ? options[:redirect] : {}
        exclude = redirect.is_a?(Hash) ? redirect[:exclude] : nil
        secure_cookies = options.key?(:secure_cookies) ? options[:secure_cookies] : true

        found = []
        found << :hsts_disabled unless hsts_ok?(options[:hsts])
        found << :secure_cookies_off unless secure_cookies
        found.concat(redirect_findings(redirect, exclude))
      rescue *READ_ERRORS
        [ :config_unreadable ]
      end

      # [findings, options to check]. Entries that answer klass and args
      # (ActionDispatch::MiddlewareStack::Middleware) are read for their
      # position and the options SSL was built with; a bare class is only
      # checked for presence.
      def middleware_findings(force_ssl, middleware)
        return [ [], [] ] if middleware.nil? || force_ssl != true

        items = middleware.to_a
        ssl_at = items.each_index.select { |index| middleware_is?(items[index], ActionDispatch::SSL) }
        return [ [ :ssl_middleware_missing ], [] ] if ssl_at.empty?
        return [ [ :ssl_middleware_ambiguous ], [] ] if ssl_at.size > 1

        ssl = items[ssl_at.first]
        return [ [], [] ] unless entry?(ssl)

        ahead_ok = items.first(ssl_at.first).all? { |item| may_run_ahead_of_ssl?(item) }
        [ ahead_ok ? [] : [ :ssl_middleware_not_first ], [ ssl.args.first ] ]
      rescue *READ_ERRORS
        [ [ :ssl_middleware_missing ], [] ]
      end

      def entry?(item)
        item.respond_to?(:klass) && item.respond_to?(:args)
      end

      def middleware_is?(item, klass)
        entry?(item) ? item.klass == klass : item.equal?(klass)
      end

      # Neither answers a request itself.
      def may_run_ahead_of_ssl?(item)
        [ ActionDispatch::AssumeSSL, ActionDispatch::HostAuthorization ].any? { |klass| middleware_is?(item, klass) }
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
