# frozen_string_literal: true

require "test_helper"
require_relative "../../../dummy/lib/lakeraven_demo_seeds"
require_relative "../../../support/allergy_write_test_helper"
require_relative "../../../support/demo_persona_keys"
require_relative "../../../support/captured_allergy_lookup_replies"

module Lakeraven
  module EHR
    # Server-rendered allergy entry from the chart (#644). Same credential and
    # patient-context story as ScreeningsController (#486).
    class AllergiesControllerTest < ActionDispatch::IntegrationTest
      include AllergyWriteTestHelper
      include CapturedAllergyLookupReplies

      DFN = "3"
      BASE = "/lakeraven-ehr/patients/#{DFN}/allergies"
      NKA_PATH = "/lakeraven-ehr/patients/#{DFN}/allergies/no_known_allergies"
      CHART = "/lakeraven-ehr/patients/#{DFN}"
      MEDICAL_ASSISTANT_KEYS = %w[provider orders_enter].freeze
      # What sign-on mints for the medical assistant: the chart option's reads, no write scope.
      MEDICAL_ASSISTANT_SCOPES = SessionScopePolicy.scope_string(security_keys: MEDICAL_ASSISTANT_KEYS, options: [ "CIAV VUECENTRIC" ])

      setup do
        @forgery_was = ActionController::Base.allow_forgery_protection
        ActionController::Base.allow_forgery_protection = true
        Lakeraven::EHR::AuditEvent.delete_all
        @demo_original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
        sign_in_clinician!(scopes: WRITE_SCOPES, keys: MEDICAL_ASSISTANT_KEYS)
        open_patient_context!(DFN)
        @tracker = TrackingAllergyGateway.new
      end

      teardown do
        ActionController::Base.allow_forgery_protection = @forgery_was
        teardown_oauth!
        Lakeraven::EHR::AuditEvent.delete_all
        if @demo_original_client
          RpmsRpc.configure { |c| c.client = @demo_original_client }
          @demo_original_client = nil
        end
      end

      def token_for(scopes:, duz: DUZ, app_name: SmartAuthentication::BROWSER_SSO_APP_NAME)
        clinician_token(scopes: scopes, duz: duz, app_name: app_name)
      end

      def patient_token(dfn: DFN, scopes: "patient/AllergyIntolerance.read patient/AllergyIntolerance.write")
        token_for(scopes: scopes, duz: dfn, app_name: "smart-patient-app")
      end

      def system_token(scopes: "system/AllergyIntolerance.read system/AllergyIntolerance.write")
        token_for(scopes: scopes, duz: nil, app_name: "backend-service")
      end

      def auth_headers(token = nil)
        return {} if token.nil?

        { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
      end

      def with_failing(klass, method, replacement)
        singleton = klass.singleton_class
        original = singleton.instance_method(method) if singleton.method_defined?(method)
        original = nil unless original&.owner == singleton

        klass.define_singleton_method(method, &replacement)
        yield
      ensure
        singleton.send(:remove_method, method)
        singleton.send(:define_method, method, original) if original
      end

      def with_broken_audit(&block)
        with_failing(AuditEvent, :create!, ->(*) { raise ActiveRecord::StatementInvalid, "audit down" }, &block)
      end

      def post_allergy(extra = {})
        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: allergy_form_params(extra).merge(authenticity_token: csrf_token)
        end
      end

      def post_nka
        with_tracking_allergy_gateway(@tracker) do
          post NKA_PATH, params: { authenticity_token: csrf_token }
        end
      end

      def follow_chart_redirect!
        follow_redirect!
        setup_chart_bearer!
        get CHART, headers: @chart_headers
      end

      # -- Chart entry points ---------------------------------------------------

      test "S-TRI-04.2 the provider, nurse and medical assistant personas, each holding PROVIDER, are offered allergy entry and record an allergy with the scopes sign-on mints" do
        %w[PROFILE,MD PROFILE,RN PROFILE,MA].each do |persona|
          keys = Roles.symbolize_keys(DemoPersonaKeys::BY_PERSONA.fetch(persona)).map(&:to_s)
          scopes = SessionScopePolicy.scope_string(security_keys: keys, options: DemoPersonaKeys::OPTIONS_BY_PERSONA.fetch(persona))
          refute_includes scopes, "AllergyIntolerance.write", "#{persona}: sign-on mints no allergy write scope"
          sign_in_clinician!(scopes: scopes, keys: keys)
          open_patient_context!(DFN)
          get CHART

          assert_response :ok
          assert_select "a[href=?]", "#{MOUNT}/patients/#{DFN}/allergies/new", { text: /record.*allergy/i }, persona
          assert_select "form[action=?][method=post]", NKA_PATH
          submits = css_select("form[action='#{NKA_PATH}'] input[type=submit], form[action='#{NKA_PATH}'] button[type=submit]")
          assert submits.any? { |node| (node["value"] || node.text).match?(/no known allergies/i) }, persona
          assert_select "a[href=?]", NKA_PATH, count: 0
          calls_before = @tracker.add_calls.length
          post_allergy
          assert_redirected_to CHART, persona
          assert_equal calls_before + 1, @tracker.add_calls.length, persona
        end
      end

      test "S-TRI-04.2 a view-only or keyless sign-on is not offered allergy entry, and its writes are refused" do
        [ %w[provider charting_view_only], %w[orders_enter] ].each do |keys|
          sign_in_clinician!(scopes: MEDICAL_ASSISTANT_SCOPES, keys: keys)
          open_patient_context!(DFN)
          get CHART
          assert_select "a[href=?]", "#{MOUNT}/patients/#{DFN}/allergies/new", { count: 0 }, keys.inspect
          assert_select "form[action=?]", NKA_PATH, { count: 0 }, keys.inspect

          post_allergy
          assert_response :forbidden, keys.inspect
          post_nka
          assert_response :forbidden, keys.inspect
        end
        assert_empty @tracker.add_calls
        assert_empty @tracker.nka_calls
      end

      test "GET no known allergies path does not record NKA" do
        setup_chart_bearer!

        with_tracking_allergy_gateway(@tracker) do
          get NKA_PATH, headers: @chart_headers
        end

        assert_includes [ 301, 302, 303, 307, 308, 404, 405 ], response.status
        assert_empty @tracker.nka_calls
      end

      # -- New form -------------------------------------------------------------

      test "GET new allergy form renders" do
        get "#{BASE}/new"

        assert_response :ok
        assert_select "form[action=?]", BASE
        assert_select "input[name=?]", "allergen_search"
      end

      # -- Search and pickers, not RPMS values (#1109) ------------------------

      test "S-TRI-04.2 the form asks for no RPMS pointer, FileMan date or symptom number" do
        get "#{BASE}/new"

        assert_select "input[name=?]", "allergen_search"
        assert_select "input[name=?]", "symptom_search"
        assert_select "input[type=datetime-local][name=?]", "allergy[originated_on]"
        assert_select "input[type=date][name=?]", "allergy[reaction_on]"
        assert_select "input[type=date][name=?]", "allergy[symptom_on]"
        %w[allergy[agent] allergy[agent_pointer] allergy[originated_at] allergy[reaction_date]
           allergy[symptoms][][ien] allergy[symptoms][][date]].each do |name|
          assert_select "input[name=?]", name, count: 0
        end
        assert_no_match(/FileMan|GMRD\(|RPMS pointer/, response.body)
      end

      test "the entry time starts at the site's now and no picker goes past it" do
        site_now = Time.new(2026, 11, 10, 14, 30, 0)
        SiteTime.reader = -> { site_now }
        SiteTime.reset

        get "#{BASE}/new"

        assert_select "input[name='allergy[originated_on]'][value=?][max=?]", "2026-11-10T14:30", "2026-11-10T14:30:00"
        assert_select "input[name='allergy[reaction_on]'][max=?]", "2026-11-10"
      ensure
        SiteTime.reader = -> { Time.now }
        SiteTime.reset
      end

      test "S-TRI-04.2 Find allergen lists RPMS's matches, each carrying the agent and its pointer" do
        seed_allergy_lookups!

        get "#{BASE}/new", params: { allergen_search: "STRAWB", allergy: { nature: "A" } }

        assert_response :ok
        values = css_select("input[type=radio][name='allergy[agent_choice]']").map { |i| i["value"] }
        assert_equal [ "6;GMRD(120.82,^STRAWBERRIES" ], values, "the synonym match is the same allergen, offered once"
        assert_select "label[data-allergen='6;GMRD(120.82,']", text: /STRAWBERRIES/
        assert_select "select[name='allergy[nature]'] option[selected][value=?]", "A"
        assert_equal [ { rpc: "ORWDAL32 ALLERGY MATCH", params: [ "STRAWB" ] } ],
                     RpmsRpc.client.received_calls.select { |c| c[:rpc] == "ORWDAL32 ALLERGY MATCH" }.map { |c| c.slice(:rpc, :params) }
      end

      test "Find symptom lists the catalog's symptoms that start with the text" do
        seed_allergy_lookups!

        get "#{BASE}/new", params: { symptom_search: "ras" }

        values = css_select("input[type=radio][name='allergy[symptom_choice]']").map { |i| i["value"] }
        assert_equal [ "133^RASH" ], values
      end

      test "S-TRI-04.2 the chosen allergen, the picked dates and the chosen symptom reach ORWDAL32 SAVE ALLERGY as RPMS's values" do
        seed_allergy_lookups!
        site_now = Time.new(2026, 11, 10, 15, 0, 0)
        SiteTime.reader = -> { site_now }
        SiteTime.reset

        post BASE, params: { authenticity_token: csrf_token, allergy: {
          agent_choice: "6;GMRD(120.82,^STRAWBERRIES", type: "F", nature: "A",
          observed_or_historical: "o", originated_on: "2026-11-10T14:30", reaction_on: "2026-11-08",
          severity: "2", symptom_choice: "133^RASH", symptom_on: "2026-11-09", comments: [ "" ]
        } }

        save = RpmsRpc.client.received_calls.find { |c| c[:rpc] == "ORWDAL32 SAVE ALLERGY" }
        assert save, "the allergy reached RPMS"
        _new_entry, dfn, edited = save[:params]
        assert_equal DFN, dfn.to_s
        assert_equal "STRAWBERRIES^6;GMRD(120.82,", edited["GMRAGNT"]
        assert_equal "3261110.1430", edited["GMRAORDT"]
        assert_equal "3261108", edited["GMRARDT"]
        assert_equal "133^RASH^3261109", edited[[ "GMRASYMP", 1 ]]
        assert_equal DUZ.to_s, edited["GMRAORIG"]
        assert_equal [ "STRAWBERRIES" ], RpmsRpc.client.received_calls
          .select { |c| c[:rpc] == "ORWDAL32 ALLERGY MATCH" }.map { |c| c[:params].first },
          "the choice was checked against RPMS's own search first"
      ensure
        SiteTime.reader = -> { Time.now }
        SiteTime.reset
      end

      test "a date later than the site's now is refused before RPMS is asked" do
        seed_allergy_lookups!
        site_now = Time.new(2026, 11, 10, 15, 0, 0)
        SiteTime.reader = -> { site_now }
        SiteTime.reset

        post BASE, params: { authenticity_token: csrf_token, allergy: {
          agent_choice: "6;GMRD(120.82,^STRAWBERRIES", type: "F", nature: "A",
          observed_or_historical: "h", originated_on: "2026-11-10T15:30"
        } }

        assert_response :unprocessable_entity
        assert_match "later than now at this site", response.body
        assert_empty RpmsRpc.client.received_calls.select { |c| c[:rpc] == "ORWDAL32 SAVE ALLERGY" }
      ensure
        SiteTime.reader = -> { Time.now }
        SiteTime.reset
      end

      test "an allergen RPMS's search does not offer is not filed" do
        seed_allergy_lookups!

        post BASE, params: { authenticity_token: csrf_token, allergy: {
          agent_choice: "125;GMRD(120.82,^STRAWBERRIES", type: "F", nature: "A",
          observed_or_historical: "h", originated_on: 1.hour.ago.strftime("%Y-%m-%dT%H:%M")
        } }

        assert_response :unprocessable_entity
        assert_match "no longer offers the chosen allergen", response.body
        assert_empty RpmsRpc.client.received_calls.select { |c| c[:rpc] == "ORWDAL32 SAVE ALLERGY" }
      end

      # The page names its patient with the chart's own banner, not a
      # "Patient #3" line of its own.
      test "the allergy form shows the patient in the same banner as the chart" do
        get CHART
        chart_banner = css_select("#patient-banner .banner").first
        assert chart_banner, "the chart shows the patient banner"

        get "#{BASE}/new"

        assert_equal chart_banner.text.squish, css_select("#patient-banner .banner").first&.text&.squish
        assert_select "main h1", text: "Record an allergy"
        assert_no_match(/Patient #/, response.body)
      end

      # Each coded field is a choice, and every choice is a code
      # RPMS accepts for a new allergy (the rpms-rpc validation the gateway runs).
      test "the allergy form offers only codes RPMS accepts" do
        get "#{BASE}/new"

        codes = ->(name) { css_select("select[name='#{name}'] option").map { |o| o["value"] }.reject(&:empty?) }
        assert_equal RpmsRpc::Allergy::NATURE, codes.call("allergy[nature]")
        assert_equal RpmsRpc::Allergy::SEVERITY, codes.call("allergy[severity]")
        assert_equal RpmsRpc::Allergy::OBHX,
                     css_select("input[type=radio][name='allergy[observed_or_historical]']").map { |i| i["value"] }
        types = codes.call("allergy[type]")
        assert_includes types, "D"
        types.each do |type|
          assert_match RpmsRpc::Allergy::TYPE, type
          assert_equal type.chars.uniq.size, type.size, "#{type} repeats a letter"
        end
      end

      # -- Severity only for an observed reaction (#1303) ----------------------
      #
      # RPMS files GMRASEVR (and GMRARDT) only for an observed reaction:
      # GMRAGUI1 makes the #120.85 entry only when GMRAOBHX is "o". A severity
      # on a historical entry is silently dropped, so the form offers severity
      # and reaction date only once "Observed in this clinic" is chosen, and a
      # forged one is refused before RPMS is asked. Tests cannot run the
      # page's script, so the contract is the server-rendered state.

      SEVERITY_SELECT = "select[name='allergy[severity]']"
      REACTION_DATE_INPUT = "input[type=date][name='allergy[reaction_on]']"
      OBSERVED_ONLY = /only to an observed reaction/i

      def assert_severity_and_reaction_date_disabled!(context)
        assert_select SEVERITY_SELECT, { count: 1 }, "#{context}: the severity select is rendered"
        assert_select REACTION_DATE_INPUT, { count: 1 }, "#{context}: the reaction date input is rendered"
        assert_select "#{SEVERITY_SELECT}[disabled]", { count: 1 }, "#{context}: severity must be disabled (not submitted)"
        assert_select "#{REACTION_DATE_INPUT}[disabled]", { count: 1 }, "#{context}: reaction date must be disabled (not submitted)"
      end

      def assert_severity_and_reaction_date_enabled!(context)
        assert_select "#{SEVERITY_SELECT}:not([disabled])", { count: 1 }, "#{context}: severity must be enabled"
        assert_select "#{REACTION_DATE_INPUT}:not([disabled])", { count: 1 }, "#{context}: reaction date must be enabled"
      end

      def save_allergy_calls
        RpmsRpc.client.received_calls.select { |c| c[:rpc] == "ORWDAL32 SAVE ALLERGY" }
      end

      def failure_alert_text
        css_select("#allergy-failure").map(&:text).join(" ").squish
      end

      # A chosen allergen from RPMS's own search, posted as the shipped form
      # posts it, with the site's clock pinned so the dates are in the past.
      # A save RPMS accepts answers "0" (GMRAGUI1.m:149; RpmsRpc::Allergy::SUCCESS_REPLY).
      def post_stand_in_allergy(fields)
        seed_allergy_lookups!
        RpmsStandIn.connection.replay("ORWDAL32 SAVE ALLERGY", "0")
        post BASE, params: { authenticity_token: csrf_token, allergy: {
          agent_choice: "6;GMRD(120.82,^STRAWBERRIES", type: "F", nature: "A",
          originated_on: "2026-11-10T14:30"
        }.merge(fields) }
      end

      def with_site_now(time = Time.new(2026, 11, 10, 15, 0, 0))
        SiteTime.reader = -> { time }
        SiteTime.reset
        yield
      ensure
        SiteTime.reader = -> { Time.now }
        SiteTime.reset
      end

      def assert_observed_only_refusal!(names_reaction_date: false)
        assert_response :unprocessable_entity
        assert_empty save_allergy_calls, "nothing may be written: ORWDAL32 SAVE ALLERGY must not be called"
        alert = failure_alert_text
        assert_match OBSERVED_ONLY, alert, "the form must say severity applies only to an observed reaction"
        assert_match(/severity/i, alert)
        assert_match(/reaction date/i, alert, "the refusal names reaction date too") if names_reaction_date
      end

      test "S-1303 a fresh allergy form offers no severity or reaction date until a choice is made" do
        get "#{BASE}/new"

        assert_response :ok
        assert_severity_and_reaction_date_disabled!("fresh form")
      end

      test "S-1303 a form re-rendered with Historical chosen offers no severity or reaction date" do
        get "#{BASE}/new", params: { allergen_search: "STRAWB", allergy: { observed_or_historical: "h" } }

        assert_response :ok
        assert_select "input[type=radio][name='allergy[observed_or_historical]'][value=h][checked]"
        assert_severity_and_reaction_date_disabled!("historical")
      end

      test "S-1303 a form re-rendered with Observed in this clinic chosen offers severity and reaction date" do
        get "#{BASE}/new", params: { allergy: { observed_or_historical: "o", severity: "2" } }

        assert_response :ok
        assert_select "input[type=radio][name='allergy[observed_or_historical]'][value=o][checked]"
        assert_severity_and_reaction_date_enabled!("observed")
        assert_select "#{SEVERITY_SELECT} option[selected][value=?]", "2"
      end

      test "S-1303 a forged severity on a historical allergy is refused and nothing is written" do
        with_site_now do
          post_stand_in_allergy(observed_or_historical: "h", severity: "3")
        end

        assert_observed_only_refusal!
        assert_severity_and_reaction_date_disabled!("historical refusal re-render")
      end

      test "S-1303 a reaction date on a historical allergy is refused and nothing is written" do
        with_site_now do
          post_stand_in_allergy(observed_or_historical: "h", reaction_on: "2026-11-08")
        end

        assert_observed_only_refusal!(names_reaction_date: true)
      end

      test "S-1303 a raw reaction_date on a historical allergy is refused and nothing is written" do
        attrs = base_allergy_scalar_attrs.except(:severity).merge(observed_or_historical: "h")
        assert_equal "3261015", attrs[:reaction_date]

        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: { authenticity_token: csrf_token, allergy: attrs }
        end

        assert_observed_only_refusal!(names_reaction_date: true)
        assert_empty @tracker.add_calls, "the gateway must not be asked to file it"
      end

      test "S-1303 a raw severity on a historical allergy posted as JSON is refused and nothing is written" do
        post_allergy_json(
          BASE,
          base_allergy_scalar_attrs.except(:reaction_date).merge(observed_or_historical: "h", severity: "2")
        )

        assert_observed_only_refusal!
        assert_empty @tracker.add_calls, "the gateway must not be asked to file it"
      end

      test "S-1303 a severity with no observed or historical choice is refused and nothing is written" do
        [ nil, "" ].each do |choice|
          @tracker = TrackingAllergyGateway.new
          attrs = base_allergy_scalar_attrs.except(:reaction_date, :observed_or_historical).merge(severity: "2")
          attrs[:observed_or_historical] = choice unless choice.nil?

          with_tracking_allergy_gateway(@tracker) do
            post BASE, params: { authenticity_token: csrf_token, allergy: attrs }
          end

          assert_response :unprocessable_entity, "observed_or_historical #{choice.inspect}"
          assert_empty @tracker.add_calls, "observed_or_historical #{choice.inspect}: nothing written"
          assert_empty save_allergy_calls, "observed_or_historical #{choice.inspect}: nothing written"
          assert_match OBSERVED_ONLY, failure_alert_text, "observed_or_historical #{choice.inspect}"
        end
      end

      test "S-1303 an observed allergy with a severity and a reaction date still reaches ORWDAL32 SAVE ALLERGY" do
        with_site_now do
          post_stand_in_allergy(observed_or_historical: "o", severity: "2", reaction_on: "2026-11-08")
        end

        save = save_allergy_calls.first
        assert save, "the observed allergy reached RPMS"
        _new_entry, dfn, edited = save[:params]
        assert_equal DFN, dfn.to_s
        assert_equal "o", edited["GMRAOBHX"]
        assert_equal "2", edited["GMRASEVR"]
        assert_equal "3261108", edited["GMRARDT"]
        refute_match OBSERVED_ONLY, response.body
      end

      test "S-1303 a refused forged severity is audited as a nothing-written refusal" do
        AuditEvent.delete_all

        assert_difference -> { AuditEvent.count }, 1 do
          with_site_now do
            post_stand_in_allergy(observed_or_historical: "h", severity: "3")
          end
        end

        assert_response :unprocessable_entity
        event = AuditEvent.recent.first
        assert_equal "4", event.outcome, "a refusal before RPMS is a minor failure, not success (0) or unknown (8)"
        refute_match(/outcome unknown/i, event.outcome_desc.to_s)
        refute_clinical_text_in_audit_outcome_desc!(event.outcome_desc)
      end

      test "S-1303 a historical allergy with no severity or reaction date is still recorded" do
        with_site_now do
          post_stand_in_allergy(observed_or_historical: "h", severity: "", reaction_on: "")
        end

        assert_redirected_to CHART
        save = save_allergy_calls.first
        assert save, "the historical allergy reached RPMS"
        edited = save[:params].last
        assert_equal "h", edited["GMRAOBHX"]
        refute edited.key?("GMRASEVR"), "no severity filed"
        refute edited.key?("GMRARDT"), "no reaction date filed"
      end

      # -- Successful writes ----------------------------------------------------

      test "S-TRI-04.2 POST allergy with valid synthetic data calls gateway once and redirects with success notice" do
        post_allergy

        assert_equal 1, @tracker.add_calls.length
        assert_redirected_to CHART
        follow_redirect!
        assert_match(/recorded|saved/i, response.body)
        refute_match(/not saved/i, response.body)
      end

      test "POST no known allergies calls gateway once and redirects with success notice" do
        post_nka

        assert_equal 1, @tracker.nka_calls.length
        assert_redirected_to CHART
        follow_redirect!
        assert_match(/recorded|saved|no known/i, response.body)
      end

      test "originator request param is ignored in favor of clinician DUZ" do
        post_allergy(originator: "00001")

        call = @tracker.add_calls.first
        assert_equal DUZ, call[:clinician_duz].to_s
        attrs = call[:attrs]
        refute_equal "00001", attrs[:originator].to_s
        refute_equal "00001", attrs["originator"].to_s
      end

      # -- Gateway failure ------------------------------------------------------

      test "POST allergy re-renders form with error when gateway fails" do
        @tracker = TrackingAllergyGateway.new(add_returns: { success: false, error: :invalid_value, message: "failed" })

        post_allergy

        assert_response :unprocessable_entity
        assert_match(/not saved/i, response.body)
        refute_match(/\bsaved\b/i, response.body.gsub(/not saved/i, ""))
        assert_select "form[action=?]", BASE
      end

      test "POST NKA shows error when gateway fails" do
        @tracker = TrackingAllergyGateway.new(nka_returns: { success: false, error: :invalid_value, message: "failed" })

        post_nka

        assert_response :unprocessable_entity
        assert_match(/not (saved|recorded)/i, response.body)
      end

      # -- Credential and scope -------------------------------------------------

      test "no token refuses create and does not call gateway" do
        reset!

        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
        end

        assert_response :unauthorized
        assert_empty @tracker.add_calls
      end

      test "patient-scoped token cannot record an allergy" do
        patient = patient_token

        with_tracking_allergy_gateway(@tracker) do
          post BASE,
               params: allergy_form_params.merge(authenticity_token: csrf_token),
               headers: auth_headers(patient)
        end

        assert_response :forbidden
        assert_empty @tracker.add_calls
      end

      test "system token cannot record an allergy" do
        with_tracking_allergy_gateway(@tracker) do
          post BASE,
               params: allergy_form_params.merge(authenticity_token: csrf_token),
               headers: auth_headers(system_token)
        end

        assert_response :forbidden
        assert_empty @tracker.add_calls
      end

      test "recording for a patient the session never opened is refused" do
        reset!
        sign_in_clinician!(scopes: WRITE_SCOPES)

        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
        end

        assert_response :forbidden
        assert_empty @tracker.add_calls
      end

      test "recording for another patient while context is open on a different patient is refused" do
        open_patient_context!("2")

        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
        end

        assert_response :forbidden
        assert_empty @tracker.add_calls
      end

      test "a patient-scoped token bound to another patient cannot open this one's allergy entry" do
        other = patient_token(dfn: "2", scopes: "patient/AllergyIntolerance.read")

        get "#{BASE}/new", headers: auth_headers(other)

        assert_response :forbidden
        assert_equal "Forbidden: Patient context mismatch", response.body
      end

      test "missing CSRF token refuses create" do
        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: allergy_form_params
        end

        assert_includes [ 403, 422 ], response.status
        assert_empty @tracker.add_calls
      end

      # -- Audit ----------------------------------------------------------------

      test "successful allergy create is audited as success" do
        AuditEvent.delete_all

        assert_difference -> { AuditEvent.count }, 1 do
          post_allergy
        end

        event = AuditEvent.recent.first
        assert_equal "C", event.action
        assert_equal "0", event.outcome
        assert_equal DUZ, event.agent_who_identifier
      end

      test "refused create is audited with failure outcome" do
        reset!
        sign_in_clinician!(scopes: WRITE_SCOPES)
        AuditEvent.delete_all
        authenticity_token = csrf_token

        assert_difference -> { AuditEvent.count }, 1 do
          with_tracking_allergy_gateway(@tracker) do
            post BASE, params: allergy_form_params.merge(authenticity_token: authenticity_token)
          end
        end

        assert_response :forbidden
        assert_equal "4", AuditEvent.recent.first.outcome
      end

      test "no allergy is written when the access cannot be recorded" do
        AuditEvent.delete_all

        with_broken_audit do
          post_allergy
        end

        assert_response :service_unavailable
        assert_empty @tracker.add_calls
        assert_equal 0, AuditEvent.count
      end

      # -- Banner refresh -------------------------------------------------------

      test "after successful add chart reload shows the new allergen in the banner" do
        post_allergy
        assert_redirected_to CHART
        # The filed entry, as RpmsRpc::Allergy.assessment returns it on the reload.
        RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, DFN, with: {
          assessed: true, nka: false,
          allergies: [ { ien: "901", allergen: SYNTHETIC_AGENT, severity: "MODERATE", signs: SYNTHETIC_SYMPTOM, altered: false } ]
        })

        follow_chart_redirect!
        assert_response :ok
        assert_includes allergies_label_text, SYNTHETIC_AGENT
        assert_allergies_state!("loaded")
      end

      test "after successful NKA chart reload shows none recorded in the banner" do
        post_nka
        assert_redirected_to CHART
        seed_nka_allergy_assessment!(DFN)

        follow_chart_redirect!
        assert_response :ok
        assert_allergies_state!("none-recorded", text_fragment: "None recorded")
      end

      # -- Spec amendment: audit after committed RPC (#644 review) ---------------

      test "POST allergy returns 503 explaining RPMS write succeeded when post-write audit fails" do
        AuditEvent.delete_all
        logs = capture_rails_logs do
          with_audit_create_failing_after_probe do
            with_tracking_allergy_gateway(@tracker) do
              post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
            end
          end
        end

        assert_equal 1, @tracker.add_calls.length
        assert_response :service_unavailable
        assert_match(/recorded/i, response.body)
        assert_match(/audit/i, response.body)
        refute_match(/not (completed|saved|recorded)/i, response.body)
        refute_match(/Allergy recorded\./, response.body)
        assert_error_log_without_clinical_text!(logs)
      end

      test "POST NKA returns 503 explaining RPMS write succeeded when post-write audit fails" do
        AuditEvent.delete_all
        logs = capture_rails_logs do
          with_audit_create_failing_after_probe do
            with_tracking_allergy_gateway(@tracker) do
              post NKA_PATH, params: { authenticity_token: csrf_token }
            end
          end
        end

        assert_equal 1, @tracker.nka_calls.length
        assert_response :service_unavailable
        assert_match(/recorded/i, response.body)
        assert_match(/audit/i, response.body)
        refute_match(/not (completed|saved|recorded)/i, response.body)
        refute_match(/No known allergies recorded\./, response.body)
        assert_error_log_without_clinical_text!(logs)
      end

      # -- Spec amendment: gateway refusal messaging (#644 review) -------------

      test "POST NKA with active allergies refusal explains patient has active allergies on file" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: {
            success: false,
            error: :active_allergies,
            message: BACKEND_PROBE_MESSAGE
          }
        )

        post_nka

        assert_response :unprocessable_entity
        assert_match(/active allerg/i, response.body)
        refute_backend_message_in_body!(response.body)
      end

      test "POST allergy with duplicate refusal explains allergy is already on file" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :duplicate, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_response :unprocessable_entity
        assert_match(/already|duplicate/i, response.body)
        refute_backend_message_in_body!(response.body)
      end

      test "POST allergy with unavailable outcome says to check chart and does not claim nothing changed" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :unavailable, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_response :unprocessable_entity
        assert_match(/unknown|could not confirm|check the chart/i, response.body)
        refute_match(/left unchanged/i, response.body)
        refute_match(/was not saved/i, response.body)
        refute_backend_message_in_body!(response.body)
      end

      test "POST NKA with unavailable outcome says to check chart and does not claim nothing changed" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :unavailable, message: BACKEND_PROBE_MESSAGE }
        )

        post_nka

        assert_response :unprocessable_entity
        assert_match(/unknown|could not confirm|check the chart/i, response.body)
        refute_match(/left unchanged/i, response.body)
        refute_match(/was not saved/i, response.body)
        refute_backend_message_in_body!(response.body)
      end

      test "POST allergy with generic gateway refusal reports not saved" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :invalid_value, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_response :unprocessable_entity
        assert_match(/not saved/i, response.body)
        refute_backend_message_in_body!(response.body)
      end

      test "POST NKA failure heading does not use double negative wording" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :invalid_value, message: BACKEND_PROBE_MESSAGE }
        )

        post_nka

        assert_response :unprocessable_entity
        refute_match(/No known allergies were not recorded/i, response.body)
      end

      # -- Spec amendment: indexed allergy params (#644 review) ------------------

      test "POST allergy with Rails indexed symptoms and comments passes them to gateway" do
        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: indexed_allergy_form_params.merge(authenticity_token: csrf_token)
        end

        assert_equal 1, @tracker.add_calls.length
        attrs = @tracker.add_calls.first[:attrs]
        symptoms = attrs[:symptoms] || attrs["symptoms"]
        comments = attrs[:comments] || attrs["comments"]

        assert symptoms.is_a?(Array), "expected symptoms as an Array, got #{symptoms.class}"
        assert_equal SYNTHETIC_SYMPTOM, symptoms.dig(0, :text) || symptoms.dig(0, "text")
        assert comments.is_a?(Array), "expected comments as an Array, got #{comments.class}"
        assert_equal SYNTHETIC_COMMENT, comments.first
      end

      test "POST allergy with malformed symptoms shape returns 422 and does not call gateway" do
        base = valid_synthetic_allergy_attrs.except(:symptoms, :comments, :originator)
        params = {
          allergy: base.merge(symptoms: "SYNTHETIC-GARBAGE-SHAPE"),
          authenticity_token: csrf_token
        }

        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: params
        end

        assert_response :unprocessable_entity
        assert_match(/not saved/i, response.body)
        assert_empty @tracker.add_calls
      end

      # -- Spec amendment: strict form parsing (#644 round-2) ------------------

      test "POST allergy with symptoms as array of strings returns 422 and does not call gateway" do
        post_raw_allergy_form(BASE, allergy_scalar_query_string + "&allergy[symptoms][]=#{CGI.escape(SYNTHETIC_SYMPTOM)}")

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with symptom rows containing only unknown keys in array form returns 422 and does not call gateway" do
        post_raw_allergy_form(BASE, allergy_scalar_query_string + "&allergy[symptoms][][name]=x")

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with indexed symptom row containing only unknown keys returns 422 and does not call gateway" do
        post_raw_allergy_form(BASE, allergy_scalar_query_string + "&allergy[symptoms][0][name]=x")

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with symptom row mixing known and unknown keys returns 422 and does not call gateway" do
        qs = allergy_scalar_query_string +
             "&allergy[symptoms][][ien]=10" \
             "&allergy[symptoms][][text]=t" \
             "&allergy[symptoms][][extra]=x"
        post_raw_allergy_form(BASE, qs)

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with non-scalar symptom date field returns 422 and does not call gateway" do
        qs = allergy_scalar_query_string +
             "&allergy[symptoms][][ien]=10" \
             "&allergy[symptoms][][text]=t" \
             "&allergy[symptoms][][date][x]=3261015"
        post_raw_allergy_form(BASE, qs)

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with comment entries that are not strings returns 422 and does not call gateway" do
        post_raw_allergy_form(
          BASE,
          allergy_scalar_query_string + "&allergy[comments][][line]=#{CGI.escape(SYNTHETIC_COMMENT)}"
        )

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with severity submitted as array returns 422 and does not call gateway" do
        post_raw_allergy_form(BASE, allergy_scalar_query_string(except: :severity) + "&allergy[severity][]=3")

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with reaction_date submitted as array returns 422 and does not call gateway" do
        post_raw_allergy_form(BASE, allergy_scalar_query_string(except: :reaction_date) + "&allergy[reaction_date][]=3261015")

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with unknown allergy field key returns 422 and does not call gateway" do
        post_raw_allergy_form(BASE, allergy_scalar_query_string + "&allergy[unknown_field]=x")

        assert_strict_allergy_form_refused!
      end

      test "POST allergy JSON with non-string comment entry returns 422 and does not call gateway" do
        post_allergy_json(
          BASE,
          base_allergy_scalar_attrs.merge(
            symptoms: [ { ien: "10", text: SYNTHETIC_SYMPTOM, date: "3261015" } ],
            comments: [ nil, "x" ]
          )
        )

        assert_strict_allergy_form_refused!
      end

      test "POST allergy with blank symptom date and valid comments reaches gateway intact" do
        base = valid_synthetic_allergy_attrs.except(:originator)
        params = {
          allergy: base.merge(
            symptoms: [ { ien: "10", text: SYNTHETIC_SYMPTOM, date: "" } ],
            comments: [ SYNTHETIC_COMMENT ]
          ),
          authenticity_token: csrf_token
        }

        with_tracking_allergy_gateway(@tracker) do
          post BASE, params: params
        end

        assert_equal 1, @tracker.add_calls.length
        attrs = @tracker.add_calls.first[:attrs]
        symptoms = attrs[:symptoms] || attrs["symptoms"]
        comments = attrs[:comments] || attrs["comments"]
        date = symptoms.dig(0, :date) || symptoms.dig(0, "date")
        assert_equal "", date.to_s
        assert_equal SYNTHETIC_COMMENT, comments.first
      end

      test "POST allergy with shipped form empty optional fields is accepted" do
        post_raw_allergy_form(BASE, shipped_allergy_form_empty_optionals_query_string)

        assert_equal 1, @tracker.add_calls.length
        assert_redirected_to CHART
      end

      # -- Spec amendment: unknown gateway outcome (#644 round-2) --------------

      test "POST allergy with malformed_reply outcome says to check chart and does not claim not saved" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :malformed_reply, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_response :unprocessable_entity
        assert_unknown_gateway_outcome!
        refute_backend_message_in_body!
      end

      test "POST NKA with malformed_reply outcome says to check chart and does not claim not saved" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :malformed_reply, message: BACKEND_PROBE_MESSAGE }
        )

        post_nka

        assert_response :unprocessable_entity
        assert_unknown_gateway_outcome!
        refute_backend_message_in_body!
      end

      test "POST allergy with empty_reply outcome says to check chart and does not claim not saved" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :empty_reply, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_response :unprocessable_entity
        assert_unknown_gateway_outcome!
        refute_backend_message_in_body!
      end

      test "POST NKA with empty_reply outcome says to check chart and does not claim not saved" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :empty_reply, message: BACKEND_PROBE_MESSAGE }
        )

        post_nka

        assert_response :unprocessable_entity
        assert_unknown_gateway_outcome!
        refute_backend_message_in_body!
      end

      test "POST allergy with unrecognized gateway error says to check chart and does not claim not saved" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :something_new, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_response :unprocessable_entity
        assert_unknown_gateway_outcome!
        refute_backend_message_in_body!
      end

      test "POST NKA with unrecognized gateway error says to check chart and does not claim not saved" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :something_new, message: BACKEND_PROBE_MESSAGE }
        )

        post_nka

        assert_response :unprocessable_entity
        assert_unknown_gateway_outcome!
        refute_backend_message_in_body!
      end

      # -- Spec amendment: pre-write refusal messaging (#644 round-2) --------

      test "POST allergy with locked refusal explains another user is editing allergies" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :locked, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_equal 1, @tracker.add_calls.length
        assert_named_allergy_not_saved_refusal!(/lock|another user|editing/i)
        refute_backend_message_in_body!
      end

      test "POST allergy with invalid_value refusal explains value was invalid or missing" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :invalid_value, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_equal 1, @tracker.add_calls.length
        assert_named_allergy_not_saved_refusal!(/invalid|missing|required/i)
        refute_backend_message_in_body!
      end

      test "POST allergy with missing_fields refusal explains value was invalid or missing" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :missing_fields, message: BACKEND_PROBE_MESSAGE }
        )

        post_allergy

        assert_equal 1, @tracker.add_calls.length
        assert_named_allergy_not_saved_refusal!(/invalid|missing|required/i)
        refute_backend_message_in_body!
      end

      # -- Spec amendment: unknown outcome + audit failure (#644 round-3) ----

      test "POST allergy with unavailable outcome and post-write audit failure returns unknown-outcome 503" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :unavailable, message: BACKEND_PROBE_MESSAGE }
        )
        logs = capture_rails_logs do
          with_audit_create_failing_after_probe do
            with_tracking_allergy_gateway(@tracker) do
              post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
            end
          end
        end

        assert_equal 1, @tracker.add_calls.length
        assert_unknown_outcome_audit_failure_503!
        assert_error_log_without_clinical_text!(logs)
      end

      test "POST NKA with unavailable outcome and post-write audit failure returns unknown-outcome 503" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :unavailable, message: BACKEND_PROBE_MESSAGE }
        )
        logs = capture_rails_logs do
          with_audit_create_failing_after_probe do
            with_tracking_allergy_gateway(@tracker) do
              post NKA_PATH, params: { authenticity_token: csrf_token }
            end
          end
        end

        assert_equal 1, @tracker.nka_calls.length
        assert_unknown_outcome_audit_failure_503!
        assert_error_log_without_clinical_text!(logs)
      end

      test "POST allergy with malformed_reply outcome and post-write audit failure returns unknown-outcome 503" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :malformed_reply, message: BACKEND_PROBE_MESSAGE }
        )
        logs = capture_rails_logs do
          with_audit_create_failing_after_probe do
            with_tracking_allergy_gateway(@tracker) do
              post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
            end
          end
        end

        assert_equal 1, @tracker.add_calls.length
        assert_unknown_outcome_audit_failure_503!
        assert_error_log_without_clinical_text!(logs)
      end

      test "POST NKA with assessment_update_failed outcome and post-write audit failure returns unknown-outcome 503" do
        @tracker = TrackingAllergyGateway.new(
          nka_returns: { success: false, error: :assessment_update_failed, message: BACKEND_PROBE_MESSAGE }
        )
        logs = capture_rails_logs do
          with_audit_create_failing_after_probe do
            with_tracking_allergy_gateway(@tracker) do
              post NKA_PATH, params: { authenticity_token: csrf_token }
            end
          end
        end

        assert_equal 1, @tracker.nka_calls.length
        assert_unknown_outcome_audit_failure_503!
        assert_error_log_without_clinical_text!(logs)
      end

      test "POST allergy with duplicate refusal and post-write audit failure still returns not completed 503" do
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :duplicate, message: BACKEND_PROBE_MESSAGE }
        )

        with_audit_create_failing_after_probe do
          with_tracking_allergy_gateway(@tracker) do
            post BASE, params: allergy_form_params.merge(authenticity_token: csrf_token)
          end
        end

        assert_equal 1, @tracker.add_calls.length
        assert_nothing_written_outcome_audit_failure_503!
      end

      # -- Spec amendment: audit row fidelity for write outcomes (#644 round-3)

      test "POST allergy with unavailable outcome audits as serious failure naming unknown write and symbol" do
        AuditEvent.delete_all
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :unavailable, message: BACKEND_PROBE_MESSAGE }
        )

        assert_difference -> { AuditEvent.count }, 1 do
          post_allergy
        end

        assert_audit_unknown_write_outcome!(AuditEvent.recent.first, :unavailable)
      end

      test "POST allergy with duplicate refusal audits as minor failure naming symbol" do
        AuditEvent.delete_all
        @tracker = TrackingAllergyGateway.new(
          add_returns: { success: false, error: :duplicate, message: BACKEND_PROBE_MESSAGE }
        )

        assert_difference -> { AuditEvent.count }, 1 do
          post_allergy
        end

        assert_audit_named_refusal_outcome!(AuditEvent.recent.first, :duplicate)
      end

      # #1303: the gateway's own observed-only guard is proof nothing was
      # written, so the page says why and the audit names the refusal.
      test "POST allergy with a gateway observed_only refusal is a nothing-written refusal" do
        AuditEvent.delete_all
        @tracker = TrackingAllergyGateway.new(add_returns: { success: false, error: :observed_only })

        assert_difference -> { AuditEvent.count }, 1 do
          post_allergy
        end

        assert_response :unprocessable_entity
        assert_match(/only to an observed reaction/i, css_select("#allergy-failure").text)
        refute_match(/outcome unknown/i, response.body)
        assert_audit_named_refusal_outcome!(AuditEvent.recent.first, :observed_only)
      end

      # -- Spec amendment: decimal Rails index keys (#644 round-3) ------------

      test "POST allergy with comment index keys 9 and 010 passes ordered comments to gateway" do
        q = allergy_scalar_query_string +
            "&allergy[comments][9]=#{CGI.escape(SYNTHETIC_NINTH_COMMENT)}" \
            "&allergy[comments][010]=#{CGI.escape(SYNTHETIC_TENTH_COMMENT)}"
        post_raw_allergy_form(BASE, q)

        assert_equal 1, @tracker.add_calls.length
        comments = gateway_attrs_list(@tracker.add_calls.first[:attrs], :comments)
        assert_equal [ SYNTHETIC_NINTH_COMMENT, SYNTHETIC_TENTH_COMMENT ], comments
      end

      test "POST allergy with comment index key 08 is accepted as decimal index 8" do
        q = allergy_scalar_query_string +
            "&allergy[comments][7]=#{CGI.escape('SYNTHETIC-SEVENTH')}" \
            "&allergy[comments][08]=#{CGI.escape(SYNTHETIC_EIGHTH_COMMENT)}" \
            "&allergy[comments][9]=#{CGI.escape(SYNTHETIC_NINTH_COMMENT)}"
        post_raw_allergy_form(BASE, q)

        refute_equal 500, response.status
        assert_equal 1, @tracker.add_calls.length
        comments = gateway_attrs_list(@tracker.add_calls.first[:attrs], :comments)
        assert_equal [ "SYNTHETIC-SEVENTH", SYNTHETIC_EIGHTH_COMMENT, SYNTHETIC_NINTH_COMMENT ], comments
      end

      test "POST allergy with symptom index key 08 is accepted as decimal index 8" do
        q = allergy_scalar_query_string +
            "&allergy[symptoms][7][ien]=10&allergy[symptoms][7][text]=SYNTH-SEVEN&allergy[symptoms][7][date]=" \
            "&allergy[symptoms][08][ien]=10&allergy[symptoms][08][text]=#{CGI.escape(SYNTHETIC_EIGHTH_SYMPTOM)}&allergy[symptoms][08][date]=" \
            "&allergy[symptoms][9][ien]=10&allergy[symptoms][9][text]=SYNTH-NINE&allergy[symptoms][9][date]="
        post_raw_allergy_form(BASE, q)

        refute_equal 500, response.status
        assert_equal 1, @tracker.add_calls.length
        symptoms = gateway_attrs_list(@tracker.add_calls.first[:attrs], :symptoms)
        texts = symptoms.map { |row| row[:text] || row["text"] }
        assert_equal [ "SYNTH-SEVEN", SYNTHETIC_EIGHTH_SYMPTOM, "SYNTH-NINE" ], texts
      end
    end
  end
end
