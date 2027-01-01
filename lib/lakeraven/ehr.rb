# frozen_string_literal: true

require "doorkeeper"
require "jwt"
require "lakeraven/ehr/version"
require "lakeraven/ehr/rpms_sessions"
require "lakeraven/ehr/reminder_delivery"
require "lakeraven/ehr/reminder_delivery/fake_adapter"
require "lakeraven/ehr/reminder_preferences/in_memory"
require "lakeraven/ehr/engine"

module Lakeraven
  module EHR
    class Configuration
      DEMO_TERMS_KINDS = %w[public reviewer].freeze

      attr_accessor :tenant_resolver, :facility_resolver, :eligibility_adapter

      # The backend the gateways talk to, by its BackendRegistry name.
      # `rpms` is the only one registered today (#646).
      attr_accessor :backend

      # Absolute URL of the OAuth token endpoint as published in
      # .well-known/smart-configuration. When set, it is the ONLY audience
      # accepted for backend-services client assertions — the expected aud is
      # never derived from the incoming request (reverse-proxy Host mismatch
      # would otherwise break clients, and a request-derived audience lets an
      # assertion minted for one host be replayed against another).
      attr_accessor :token_endpoint_url

      # Optional provider of additional Observation model instances for a
      # patient (callable, dfn -> [Observation]). The live RPC path carries
      # vitals only, so a deployment that can source other observation types
      # (laboratory results from another backend, a synthetic fixture set)
      # plugs them in here and they are served through the same Observation
      # serializer and search filters.
      #
      # This is a TRUST BOUNDARY: the callable is deployment-supplied code that
      # injects clinical resources into a patient's chart. Everything it returns
      # is filtered to the requested patient (SupplementalClinicalResources),
      # because a mis-keyed fixture set or an adapter bug must not become a way
      # around the patient compartment the rest of the engine enforces. It
      # carries no provenance or attribution of its own -- a supplemental row is
      # indistinguishable in the response from a wire-sourced one -- so it is
      # defensible as a narrow escape hatch for known wire gaps, not as a second
      # write path into the chart.
      attr_accessor :supplemental_observations_provider

      # The same shape for AllergyIntolerance. The live RPC path (ORQQAL LIST)
      # carries only allergen, reaction and severity text; coded,
      # criticality-bearing allergies come from here. Same trust boundary.
      attr_accessor :supplemental_allergy_intolerances_provider

      # The site's limits on a signed-in browser session, after NIST SP
      # 800-63B-3 at AAL2: re-authenticate after 30 minutes of inactivity, and
      # at least every 12 hours however active the user is. A site may lower
      # them; its HIPAA automatic-logoff policy is the place to say so.
      #
      # session_idle_limit caps how long a session may sit idle. A user's RPMS
      # idle limit (their DTIME, read at sign-on) may only shorten it: DTIME is
      # a terminal setting, and PROFILE,MD's 9999 seconds would hold a chart
      # open in a browser for nearly three hours.
      attr_accessor :session_idle_limit
      # session_lifetime is how long a session lasts from sign-on, and how long
      # its SMART token is valid.
      attr_accessor :session_lifetime

      # The name in the page header and at the end of every <title>. One
      # setting, so the product's name in the chrome can change without
      # touching a view; which name belongs there is still open (see
      # docs/adr, "product name in the chrome").
      attr_accessor :product_name

      # When true (the default), ClientIp trusts X-Forwarded-For from
      # config.action_dispatch.trusted_proxies. A direct-LAN deployment,
      # where clients reach the app with no reverse proxy, sets this to
      # false so the client address is REMOTE_ADDR and a caller-supplied
      # forwarded header cannot choose a rate-limit or login bucket.
      attr_accessor :trust_forwarded_for

      # A demo instance, with synthetic data (#952). When true, every page
      # carries a test-environment banner and sign-in waits until the visitor
      # accepts the demo's terms. Off unless DEMO_MODE is exactly "1", so a
      # real deployment never shows it.
      attr_accessor :demo_mode

      # Site id => { name:, phone:, lead_hours:, resource_ids: }. Empty: no reminders.
      attr_accessor :reminder_sites
      # Host delivery adapter (`deliver(channel:, address:, template_id:, variables:)`). nil: send nothing.
      attr_accessor :reminder_delivery
      # Host preference source (`for(dfn)` => { channel:, address: }). nil: send nothing.
      attr_accessor :reminder_preference_source

      # Per-deployment wording and links for the demo terms page (#1306), from
      # DEMO_TERMS_KIND ("public" or "reviewer"), DEMO_TERMS_URL (the full
      # terms) and DEMO_FEEDBACK_URL (where visitors leave feedback). All
      # default to nil: a deployment names its own, and the page never points
      # at an outside address or claims to be public unless told to.
      attr_reader :demo_terms_kind, :demo_terms_url, :demo_feedback_url

      def demo_terms_kind=(value)
        @demo_terms_kind = DEMO_TERMS_KINDS.include?(value) ? value : nil
      end

      def demo_terms_url=(value)
        @demo_terms_url = http_url(value)
      end

      def demo_feedback_url=(value)
        @demo_feedback_url = http_url(value)
      end

      # The TIU DOCUMENT DEFINITION (#8925.1) a progress note written from
      # the chart is filed under (#1001), from PROGRESS_NOTE_TITLE_IEN when
      # the configuration is built. Only a string of digits naming a positive
      # integer sets it. There is no default: a site that has not named its
      # title gets no note form, rather than notes filed under a guess.
      attr_reader :progress_note_title_ien

      # The whole value must be digits: \z, not $, so a second line cannot
      # carry a number past the check.
      TITLE_IEN_FORMAT = /\A[0-9]+\z/

      def initialize
        @progress_note_title_ien = positive_ien(ENV["PROGRESS_NOTE_TITLE_IEN"])
        @demo_mode = ENV["DEMO_MODE"] == "1"
        self.demo_terms_kind = ENV["DEMO_TERMS_KIND"]
        self.demo_terms_url = ENV["DEMO_TERMS_URL"]
        self.demo_feedback_url = ENV["DEMO_FEEDBACK_URL"]
        @product_name = "Lakeraven EHR"
        @trust_forwarded_for = true
        @session_idle_limit = 30.minutes
        @session_lifetime = 12.hours
        @tenant_resolver = ->(request) {
          value = request.headers["X-Tenant-Identifier"].to_s.strip
          value.empty? ? nil : value
        }
        @facility_resolver = ->(request) {
          value = request.headers["X-Facility-Identifier"].to_s.strip
          value.empty? ? nil : value
        }
        @eligibility_adapter = MockEligibilityAdapter.new
        @backend = :rpms
        @reminder_sites = {}
        @reminder_delivery = nil
        @reminder_preference_source = nil
      end

      private

      # The URL string when it is absolute http(s) with a host and no userinfo, else nil.
      def http_url(value)
        uri = URI.parse(value.to_s)
        value.to_s if uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.blank?
      rescue URI::InvalidURIError
        nil
      end

      def positive_ien(value)
        return unless value.is_a?(String) && value.match?(TITLE_IEN_FORMAT)

        ien = Integer(value, 10)
        ien if ien.positive?
      end
    end

    class << self
      def configuration
        @configuration ||= Configuration.new
      end

      def configure
        yield(configuration)
      end

      def reset_configuration!
        @configuration = Configuration.new
      end
    end
  end
end
