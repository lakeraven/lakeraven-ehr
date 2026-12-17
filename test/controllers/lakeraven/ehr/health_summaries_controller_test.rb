# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/patient_banner_test_helper"
require_relative "../../../support/health_summary_report_text"

module Lakeraven
  module EHR
    # A patient's RPMS health summary in the chart, by type (#1339). Read only.
    # The stand-in answers RpmsRpc::HealthSummary with the broker client's own
    # shapes (summary_types, for_patient), so HealthSummaryGateway's checks run
    # end to end. Every failure fails closed: the page never shows a partial or
    # empty summary as complete.
    class HealthSummariesControllerTest < ActionDispatch::IntegrationTest
      include PatientBannerTestHelper
      include IhsFeatureAvailabilityTestHelper

      DFN = "3"
      OTHER_DFN = "2"
      SUMMARY = "#{MOUNT}/patients/#{DFN}/health_summary".freeze
      TYPES = [ { ien: "7", name: "ADULT REGULAR" }, { ien: "9", name: "PEDIATRIC" } ].freeze
      SCOPES = "#{BANNER_SCOPES} user/DocumentReference.read".freeze
      BROKER_SECRET = "BROKER-FAULT-QX7731"
      ERROR_SUMMARY_SECRET = "ERROR-SUMMARY-ZP4410"

      # raw_content is the complete report the sections were parsed from.
      def summary_for(type, sections: default_sections, raw_content: HealthSummaryReportText.report(type, sections))
        { type: type, generated_at: Time.new(2026, 12, 1, 9, 0, 0), sections: sections, raw_content: raw_content }
      end

      def default_sections
        [
          { name: "DEMOGRAPHICS", content: "DEMOPATIENT,MARA  F  DOB 06/30/1997\n" },
          { name: "IMMUNIZATIONS", content: "TD  06/01/2020\n" }
        ]
      end

      setup do
        enable_forgery_protection!
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! do |rpms|
          LakeravenDemoSeeds.seed(rpms)
          rpms.answer(RpmsRpc::HealthSummary, :summary_types, with: TYPES.map(&:dup))
          rpms.answer(RpmsRpc::HealthSummary, :for_patient) { |_dfn, summary_type: nil, **| summary_for(summary_type) }
        end
        sign_in_clinician!(scopes: SCOPES)
        open_patient_context!(DFN)
      end

      teardown do
        teardown_restricted_backend
        restore_forgery_protection!
        teardown_oauth!
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      def page
        Nokogiri::HTML(response.body)
      end

      def summary_calls
        RpmsStandIn.calls(RpmsRpc::HealthSummary, :for_patient)
      end

      def type_calls
        RpmsStandIn.calls(RpmsRpc::HealthSummary, :summary_types)
      end

      def answer_summary(value = nil, &block)
        if block
          RpmsStandIn.answer(RpmsRpc::HealthSummary, :for_patient, &block)
        else
          RpmsStandIn.answer(RpmsRpc::HealthSummary, :for_patient, with: value)
        end
      end

      def assert_summary_unreadable!(status: :service_unavailable)
        assert_response status
        node = page.at_css("#health-summary-unreadable")
        assert node, "expected #health-summary-unreadable in: #{response.body[0, 600]}"
        assert_match(/could not be read/i, node.text)
        assert_nil page.at_css("#health-summary"), "no summary may be shown as complete"
        assert_empty page.css("section.health-summary-section")
        refute_match(/no sections/i, response.body)
        refute_includes response.body, BROKER_SECRET
        refute_includes response.body, ERROR_SUMMARY_SECRET
        node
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

      # -- Route --------------------------------------------------------------

      test "the health summary route is patient_health_summary, digits only" do
        assert_equal SUMMARY, Engine.routes.url_helpers.patient_health_summary_path(dfn: DFN)
        assert_equal({ controller: "lakeraven/ehr/health_summaries", action: "show", dfn: DFN },
                     Engine.routes.recognize_path("/patients/#{DFN}/health_summary", method: :get))
        assert_raises(ActionController::RoutingError) do
          Engine.routes.recognize_path("/patients/abc/health_summary", method: :get)
        end
      end

      # -- Credentials --------------------------------------------------------

      test "a token without DocumentReference read is forbidden and RPMS is not asked for any health summary read" do
        sign_in_clinician!(scopes: BANNER_SCOPES)
        open_patient_context!(DFN)

        get SUMMARY

        assert_response :forbidden
        assert_empty summary_calls
        assert_empty type_calls
        assert_nil page.at_css("#health-summary")
      end

      test "a patient-scoped token bound to another patient cannot read this one's health summary" do
        other = clinician_token(scopes: "patient/DocumentReference.read", app_name: "smart-patient-app", duz: OTHER_DFN)

        get SUMMARY, headers: bearer_headers(other)

        assert_response :forbidden
        assert_equal "Forbidden: Patient context mismatch", response.body
        assert_empty summary_calls
        assert_empty type_calls
      end

      # -- Session patient context, credential, capability --------------------

      def assert_no_health_summary_read!
        assert_empty summary_calls, "no health summary may be asked for"
        assert_empty type_calls, "no summary type list may be read"
        assert_nil page.at_css("#health-summary")
      end

      test "a valid DocumentReference token with no patient context opened in the session is forbidden, no RPMS call" do
        reset! # a fresh browser session: signed in, but no patient context opened
        sign_in_clinician!(scopes: SCOPES)

        get SUMMARY

        assert_response :forbidden
        assert_no_health_summary_read!
      end

      test "the session's context opened for another patient does not open this one's health summary" do
        reset!
        sign_in_clinician!(scopes: SCOPES)
        open_patient_context!(OTHER_DFN)

        get SUMMARY

        assert_response :forbidden
        assert_no_health_summary_read!
      end

      test "no token at all is unauthorized and no health summary is read" do
        reset! # a fresh browser: no session, no credential

        get SUMMARY

        assert_response :unauthorized
        assert_no_health_summary_read!
      end

      test "a backend without pcc_screens says the feature is not available and reads no health summary" do
        with_restricted_backend(capabilities: BackendRegistry::CAPABILITIES.without(:pcc_screens)) do
          get SUMMARY
        end

        assert_response :not_found
        assert_match(/not available on this system/i, response.body)
        assert_no_health_summary_read!
      end

      # -- Rendering ----------------------------------------------------------

      test "with no type, the default ADULT REGULAR summary is shown in its sections" do
        get SUMMARY

        assert_response :success
        container = page.at_css("#health-summary")
        assert container, "expected #health-summary"
        assert_equal "ADULT REGULAR", container["data-summary-type"]

        sections = page.css("section.health-summary-section")
        assert_equal 2, sections.size
        headings = sections.map { |s| s.at_css("h1, h2, h3, h4, h5, h6")&.text&.strip }
        assert_equal [ "DEMOGRAPHICS", "IMMUNIZATIONS" ], headings
        assert_includes sections.first.at_css("pre")&.text.to_s, "DEMOPATIENT,MARA  F  DOB 06/30/1997"
        assert_includes sections.last.at_css("pre")&.text.to_s, "TD  06/01/2020"

        assert_equal 1, summary_calls.size
        assert_equal [ DFN ], summary_calls.first[:args].map(&:to_s)
        assert_equal "ADULT REGULAR", summary_calls.first[:kwargs][:summary_type]
      end

      test "the type picker is a GET form to this page offering exactly the site's types, the shown one selected" do
        get SUMMARY

        assert_response :success
        form = page.at_css("form#health-summary-type-picker")
        assert form, "expected form#health-summary-type-picker"
        assert_equal "get", form["method"].to_s.downcase
        assert_equal SUMMARY, URI.parse(form["action"].to_s).path
        select = form.at_css("select[name=type]")
        assert select, "expected select[name=type]"
        options = select.css("option")
        assert_equal [ "ADULT REGULAR", "PEDIATRIC" ], options.map { |o| (o["value"] || o.text).strip }
        selected = options.select { |o| o.key?("selected") }
        assert_equal [ "ADULT REGULAR" ], selected.map { |o| (o["value"] || o.text).strip }
      end

      test "choosing PEDIATRIC requests the PEDIATRIC summary for the patient" do
        get SUMMARY, params: { type: "PEDIATRIC" }

        assert_response :success
        assert_equal "PEDIATRIC", page.at_css("#health-summary")&.[]("data-summary-type")
        assert_equal 1, summary_calls.size
        assert_equal [ DFN ], summary_calls.first[:args].map(&:to_s)
        assert_equal "PEDIATRIC", summary_calls.first[:kwargs][:summary_type]
        selected = page.css("form#health-summary-type-picker select[name=type] option").select { |o| o.key?("selected") }
        assert_equal [ "PEDIATRIC" ], selected.map { |o| (o["value"] || o.text).strip }
      end

      test "a type name is matched case-insensitively and sent in the site's spelling" do
        get SUMMARY, params: { type: "pediatric" }

        assert_response :success
        assert_equal "PEDIATRIC", summary_calls.first&.dig(:kwargs, :summary_type)
        assert_equal "PEDIATRIC", page.at_css("#health-summary")&.[]("data-summary-type")
      end

      test "a leading-zero dfn asks for the canonical dfn" do
        open_patient_context!("03")

        get "#{MOUNT}/patients/03/health_summary"

        assert_response :success
        assert_equal [ [ "3" ] ], summary_calls.map { |c| c[:args].map(&:to_s) }
      end

      test "section text is HTML-escaped" do
        answer_summary(summary_for("ADULT REGULAR", sections: [
          { name: "DEMOGRAPHICS", content: "<script>alert('hs')</script>\n" }
        ]))

        get SUMMARY

        assert_response :success
        refute_includes response.body, "<script>alert('hs')</script>"
        assert_includes page.at_css("section.health-summary-section pre")&.text.to_s, "<script>alert('hs')</script>"
      end

      test "a site type name and a section name carrying markup render escaped" do
        evil_type = %("><img src=x onerror=alert(1)>)
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types,
                           with: [ { ien: "7", name: "ADULT REGULAR" }, { ien: "13", name: evil_type } ])
        answer_summary do |_dfn, summary_type: nil, **|
          summary_for(summary_type, sections: [
            { name: "<b>bold</b>", content: "DEMOPATIENT,MARA  F  DOB 06/30/1997\n" }
          ])
        end

        get SUMMARY, params: { type: evil_type }

        assert_response :success
        container = page.at_css("#health-summary")
        assert container, "expected #health-summary"
        assert_equal evil_type, container["data-summary-type"]
        assert_empty page.css("img[onerror]"), "no img[onerror] element may be rendered"
        assert_empty page.css("img"), "the type name renders no img element"
        assert_empty container.css("b"), "no b element inside #health-summary"
        assert_equal "<b>bold</b>", container.at_css("section.health-summary-section h3")&.text&.strip
        refute_includes response.body, evil_type
        refute_includes response.body, "<b>bold</b>"
        assert_includes response.body, "&lt;b&gt;bold&lt;/b&gt;"
        assert_includes response.body, "&lt;img src=x onerror=alert(1)&gt;"
        assert_equal evil_type, summary_calls.first&.dig(:kwargs, :summary_type)
      end

      test "no type and ADULT REGULAR is not a site type: the user is asked to pick one and no summary is requested" do
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types,
                           with: [ { ien: "9", name: "PEDIATRIC" }, { ien: "11", name: "DIABETES STANDARD" } ])

        get SUMMARY

        assert_response :success
        assert page.at_css("#health-summary-choose-type"), "expected #health-summary-choose-type"
        assert_empty summary_calls
        assert_nil page.at_css("#health-summary")
        options = page.css("form#health-summary-type-picker select[name=type] option").map { |o| (o["value"] || o.text).strip }
        assert_equal [ "PEDIATRIC", "DIABETES STANDARD" ], options.reject(&:empty?)
      end

      test "an unknown type is refused (422): not defined at this site, no summary requested" do
        get SUMMARY, params: { type: "NOT A TYPE" }

        assert_response :unprocessable_content
        node = page.at_css("#health-summary-unknown-type")
        assert node, "expected #health-summary-unknown-type"
        assert_match(/not defined at this site/i, node.text)
        assert_empty summary_calls
        assert_nil page.at_css("#health-summary")
        assert_empty page.css("section.health-summary-section")
      end

      # -- Fail closed --------------------------------------------------------

      test "for_patient raises an RpcError: 503, could not be read, the broker's message not shown" do
        answer_summary { |*, **| raise RpmsRpc::Client::RpcError, BROKER_SECRET }

        get SUMMARY

        assert_summary_unreadable!
      end

      test "for_patient answers the error summary: 503, could not be read, its message not shown" do
        answer_summary({ type: "ERROR", generated_at: Time.now, sections: [], error: ERROR_SUMMARY_SECRET })

        get SUMMARY

        assert_summary_unreadable!
      end

      test "for_patient answers a summary with zero sections: 503, could not be read, never 'no sections'" do
        answer_summary(summary_for("ADULT REGULAR", sections: []))

        get SUMMARY

        assert_summary_unreadable!
      end

      test "for_patient answers nil: 503, could not be read" do
        answer_summary(nil)

        get SUMMARY

        assert_summary_unreadable!
      end

      test "for_patient answers a non-Hash: 503, could not be read" do
        answer_summary("ADULT REGULAR")

        get SUMMARY

        assert_summary_unreadable!
      end

      test "for_patient answers a summary of another type than the one requested: 503, could not be read" do
        answer_summary(summary_for("PEDIATRIC"))

        get SUMMARY

        assert_summary_unreadable!
        refute_includes response.body, "DEMOPATIENT,MARA  F  DOB"
      end

      test "for_patient answers a report cut off before its END line: 503, could not be read, no summary" do
        sections = default_sections
        answer_summary(summary_for("ADULT REGULAR", sections: sections,
                                   raw_content: HealthSummaryReportText.report("ADULT REGULAR", sections, ending: false)))

        get SUMMARY

        assert_summary_unreadable!
        refute_includes response.body, "DEMOPATIENT,MARA  F  DOB"
        refute_includes response.body, "TD  06/01/2020"
      end

      test "for_patient answers a report that faulted after partial output: 503, the fault text never shown" do
        fault = RpmsRpc::HealthSummary::REPORT_FAULT
        sections = [
          { name: "DEMOGRAPHICS", content: "DEMOPATIENT,MARA  F  DOB 06/30/1997\n#{fault}\n#{HealthSummaryReportText::FAULT_DETAIL}\n" }
        ]
        answer_summary(summary_for("ADULT REGULAR", sections: sections,
                                   raw_content: HealthSummaryReportText.faulted_report("ADULT REGULAR", default_sections.first(1))))

        get SUMMARY

        assert_summary_unreadable!
        refute_includes response.body, fault
        refute_includes response.body, "The error was"
        refute_includes response.body, "GVUNDEF"
        refute_includes response.body, "DEMOPATIENT,MARA  F  DOB"
      end

      test "summary_types answers nil: 503, could not be read, and no summary is requested" do
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types, with: nil)

        get SUMMARY

        assert_summary_unreadable!
        assert_empty summary_calls
      end

      test "summary_types raises an RpcError: 503, could not be read, and no summary is requested" do
        RpmsStandIn.answer(RpmsRpc::HealthSummary, :summary_types) { |*| raise RpmsRpc::Client::RpcError, BROKER_SECRET }

        get SUMMARY

        assert_summary_unreadable!
        assert_empty summary_calls
      end

      # RpmsUserScope#rpms_identity_missing: a signed-in session whose RPMS
      # call finds no connection of its own cannot be used. It is ended (token
      # revoked, session cleared) and the user signs in again; it is never
      # kept behind a 503.
      [ :summary_types, :for_patient ].each do |call|
        test "#{call} raises NotConfiguredError in a signed-in session: the session ends and the user signs in again" do
          RpmsStandIn.answer(RpmsRpc::HealthSummary, call) { |*, **| raise RpmsRpc::NotConfiguredError, BROKER_SECRET }

          get SUMMARY

          assert_response :redirect
          assert_match %r{/login\z}, response.location
          refute_includes response.body, BROKER_SECRET
          assert @clinician_token.reload.revoked?, "the session's token must be revoked"

          RpmsStandIn.answer(RpmsRpc::HealthSummary, call, with: call == :summary_types ? TYPES.map(&:dup) : summary_for("ADULT REGULAR"))
          get SUMMARY
          refute_equal 200, response.status, "the ended session must not read a summary"
          assert_nil page.at_css("#health-summary")
        end
      end

      test "RPMS refuses the summary to this user: 403, could not be read, not permitted, no sections" do
        answer_summary { |*, **| raise RpmsRpc::Client::RpcRefusedError, BROKER_SECRET }

        get SUMMARY

        node = assert_summary_unreadable!(status: :forbidden)
        assert_match(/not permitted|refused/i, node.text)
      end

      # -- Audit --------------------------------------------------------------

      test "opening the summary is recorded against the patient and the provider" do
        AuditEvent.delete_all

        get SUMMARY

        assert_response :success
        assert AuditEvent.where(entity_identifier: DFN, agent_who_identifier: DUZ).exists?,
               "expected an AuditEvent for patient #{DFN} by DUZ #{DUZ}; got " \
               "#{AuditEvent.all.map { |e| [ e.entity_identifier, e.agent_who_identifier ] }.inspect}"
      end

      test "when the access cannot be recorded no section is shown" do
        # Guard: without the route a 404 would pass the refutations below vacuously.
        assert_equal "lakeraven/ehr/health_summaries",
                     Engine.routes.recognize_path("/patients/#{DFN}/health_summary", method: :get)[:controller]

        with_broken_audit { get SUMMARY }

        refute_equal 200, response.status, "an unrecorded read must not answer 200"
        refute_equal 404, response.status
        assert_empty Nokogiri::HTML(response.body).css("section.health-summary-section")
        refute_includes response.body, "DEMOPATIENT,MARA  F  DOB"
        refute_includes response.body, "TD  06/01/2020"
      end
    end
  end
end
