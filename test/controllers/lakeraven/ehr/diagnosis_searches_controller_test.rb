# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/patient_banner_test_helper"

module Lakeraven
  module EHR
    # Find a diagnosis lists one row per SNOMED CT concept, with the terms that
    # matched under it, and counts concepts (#1307). The gateway stands in for
    # RPMS here; test/gateways/lakeraven/ehr/terminology_gateway_grouping_test.rb reads
    # a captured reply.
    class DiagnosisSearchesControllerTest < ActionDispatch::IntegrationTest
      include PatientBannerTestHelper

      PROVIDER = %w[provider].freeze
      TYPE2 = {
        concept_id: "44054006", dts_id: "44054", fsn: "Diabetes mellitus type 2 (disorder)", preferred_term: "Diabetes type 2",
        icd: [ "E11.9" ],
        terms: [ "Diabetes type 2", "Diabetes mellitus type II", "Diabetes mellitus - adult onset", "Diabetes mellitus type 2" ]
      }.freeze

      setup do
        enable_forgery_protection!
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
        RpmsStandIn.answer(TerminologyGateway, :words_starting, with: [ "diabetes" ])
      end

      teardown do
        restore_forgery_protection!
        teardown_oauth!
        RpmsStandIn.reset!
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      test "a concept shows once, with its name, codes and each matching synonym under it" do
        RpmsStandIn.answer(TerminologyGateway, :search, with: found([ TYPE2 ]))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_response :ok
        assert_select "#diagnosis-search-results tr[data-concept-id='44054006']", 1 do
          assert_select "th a[href=?]", "#{MOUNT}/diagnosis_search/concepts/44054", text: /Diabetes mellitus type 2 \(disorder\)/
          assert_select "td[data-snomed]", text: "44054006"
          assert_select "td[data-icd]", text: /E11\.9/
          assert_select "[data-term]", 4
          TYPE2[:terms].each { |term| assert_select "[data-term]", text: term }
        end
      end

      test "the heading counts concepts and a sighted user sees it" do
        concepts = (1..18).map { |n| TYPE2.merge(concept_id: "#{n}00", dts_id: n.to_s, terms: [ "Term #{n}" ]) }
        RpmsStandIn.answer(TerminologyGateway, :search, with: found(concepts))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_select "#diagnosis-search-results caption", text: /18 SNOMED CT concepts/
        assert_select "#diagnosis-search-results caption.sr-only", 0
        assert_select "#diagnosis-search-results caption [class~=sr-only]", 0
      end

      test "a failed search says it could not be completed, not that nothing matched" do
        RpmsStandIn.answer(TerminologyGateway, :search) { |*| raise RpmsRpc::Client::RpcError, "RPMS did not answer" }
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_response :service_unavailable
        assert_select "#rpms-unavailable"
        assert_not_includes response.body, "0 SNOMED CT concepts"
        assert_not_includes response.body, "No SNOMED CT concept"
        assert_includes response.body, "The search could not be completed."
      end

      test "no match still says so, with the markup hooks other steps use" do
        RpmsStandIn.answer(TerminologyGateway, :search, with: found([]))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "zzzz" }
        assert_response :ok
        assert_select "#diagnosis-search-none"
      end

      test "the words that match stay linked" do
        RpmsStandIn.answer(TerminologyGateway, :search, with: found([ TYPE2 ]))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diab" }
        assert_select "#diagnosis-search-words a", text: "diabetes"
      end

      test "a reply that may be cut off says more concepts may match, and still counts concepts" do
        RpmsStandIn.answer(TerminologyGateway, :search, with: found([ TYPE2 ], may_have_more: true))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_response :ok
        assert_select "#diagnosis-search-more", text: /RPMS returns its first #{TerminologyGateway::SEARCH_LIMIT} matching terms, so more concepts may match\./
        assert_select "#diagnosis-search-results caption", text: /1 SNOMED CT concept/
      end

      test "a complete reply has no more-may-match note" do
        RpmsStandIn.answer(TerminologyGateway, :search, with: found([ TYPE2 ]))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_response :ok
        assert_select "#diagnosis-search-more", 0
      end

      test "a concept with no names is labelled by its own id, never the URL" do
        RpmsStandIn.answer(TerminologyGateway, :search, with: found([ TYPE2.merge(fsn: "", preferred_term: "") ]))
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_select "#diagnosis-search-results tr[data-concept-id='44054006'] th a", text: "SNOMED CT 44054006"
      end

      test "a refused search is a 403 saying RPMS refused it" do
        RpmsStandIn.answer(TerminologyGateway, :search) { |*| raise RpmsRpc::Client::RpcRefusedError, "RPMS refused this request" }
        sign_in_as(PROVIDER)
        get "#{MOUNT}/diagnosis_search", params: { q: "diabetes" }
        assert_response :forbidden
        assert_includes response.body, "The search could not be completed."
        assert_includes response.body, "RPMS refused this request"
      end

      private

      def found(concepts, may_have_more: false)
        TerminologyGateway::Search.new(concepts: concepts, may_have_more: may_have_more)
      end

      def sign_in_as(keys)
        @clinician_token = clinician_token(scopes: BANNER_SCOPES)
        post "#{MOUNT}/test_session", params: { duz: DUZ, user_type: "provider", security_keys: keys.join(","),
                                                smart_token: @clinician_token.plaintext_token || @clinician_token.token }
        @csrf_token = nil
      end
    end
  end
end
