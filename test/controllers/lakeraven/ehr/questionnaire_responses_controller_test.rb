# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Stored PHQ-9 / GAD-7 screenings served as US Core QuestionnaireResponse
    # (#1021): `patient` search and read, behind the FHIR surface gate and
    # Part2EgressFilter. Synthetic data only.
    class QuestionnaireResponsesControllerTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      BASE = "/lakeraven-ehr/QuestionnaireResponse"
      US_CORE_QR = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-questionnaireresponse"
      PHQ9_CANONICAL = "http://loinc.org/q/44249-1"
      GAD7_CANONICAL = "http://loinc.org/q/69737-5"
      # Item 9 stays 0 so the PHQ-9 raises no self-harm flag: total 8, mild.
      PHQ9_ANSWERS = ScreeningInstrument::PHQ9.link_ids.index_with { |id| id == "44260-8" ? 0 : 1 }.freeze

      setup do
        setup_smart_auth(scopes: "system/QuestionnaireResponse.read")
        ScreeningResponse.delete_all
        @phq9 = create_screening("1", "phq-9", PHQ9_ANSWERS, total: 8, band: "mild")
        @gad7 = create_screening("1", "gad-7", ScreeningInstrument::GAD7.link_ids.index_with { 1 },
                                 total: 7, band: "mild", source: "pre-visit", administered_by: nil)
        @other = create_screening("2", "phq-9", PHQ9_ANSWERS, total: 8, band: "mild")
      end

      teardown do
        ScreeningResponse.delete_all
        teardown_smart_auth
      end

      test "GET /QuestionnaireResponse?patient=1 returns a searchset Bundle of that patient's screenings" do
        get BASE, params: { patient: "1" }, headers: @headers

        assert_response :ok
        assert_match %r{application/fhir\+json}, response.content_type
        bundle = JSON.parse(response.body)
        assert_equal "Bundle", bundle["resourceType"]
        assert_equal "searchset", bundle["type"]
        ids = bundle["entry"].map { |e| e.dig("resource", "id") }
        assert_equal [ "1-#{@phq9.id}", "1-#{@gad7.id}" ].sort, ids.sort
        refute_includes ids, "2-#{@other.id}"
        assert(bundle["entry"].all? { |e| e.dig("resource", "resourceType") == "QuestionnaireResponse" })
      end

      test "patient=Patient/1 is accepted" do
        get BASE, params: { patient: "Patient/1" }, headers: @headers

        assert_response :ok
        assert_equal 2, JSON.parse(response.body)["entry"].size
      end

      test "search without patient is a 400 OperationOutcome" do
        get BASE, headers: @headers

        assert_response :bad_request
        assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
      end

      test "a PHQ-9 resource has the US Core shape" do
        qr = read_resource("1-#{@phq9.id}")

        assert_equal "QuestionnaireResponse", qr["resourceType"]
        assert_equal "1-#{@phq9.id}", qr["id"]
        assert_includes qr.dig("meta", "profile"), US_CORE_QR
        assert_equal PHQ9_CANONICAL, qr["questionnaire"]
        assert_equal "completed", qr["status"]
        assert_equal "Patient/1", qr.dig("subject", "reference")
        assert_equal @phq9.effective_at.iso8601, Time.iso8601(qr["authored"]).utc.iso8601
        assert_equal "Practitioner/99999", qr.dig("author", "reference")
        assert_items(qr, ScreeningInstrument::PHQ9)
      end

      test "a GAD-7 pre-visit resource is authored by the patient" do
        qr = read_resource("1-#{@gad7.id}")

        assert_includes qr.dig("meta", "profile"), US_CORE_QR
        assert_equal GAD7_CANONICAL, qr["questionnaire"]
        assert_equal "Patient/1", qr.dig("author", "reference")
        assert_items(qr, ScreeningInstrument::GAD7)
      end

      test "search entries carry the same resources as read" do
        read = read_resource("1-#{@phq9.id}")
        get BASE, params: { patient: "1" }, headers: @headers
        entry = JSON.parse(response.body)["entry"].map { |e| e["resource"] }.find { |r| r["id"] == "1-#{@phq9.id}" }

        assert_equal read, entry
      end

      test "an unknown id is a 404" do
        read_resource("1-#{@phq9.id}") # the route works; only this id is unknown
        get "#{BASE}/1-999999", headers: @headers

        assert_response :not_found
      end

      test "another patient's row read under patient 1's id is a 404" do
        read_resource("1-#{@phq9.id}") # the route works; only this row is another patient's
        get "#{BASE}/1-#{@other.id}", headers: @headers

        assert_response :not_found
        refute_includes response.body, "44250-9"
      end

      test "a row that fails its own invariants is not served and nothing is coerced" do
        @phq9.update_columns(total_score: 999)
        broken = create_screening("1", "phq-9", PHQ9_ANSWERS, total: 8, band: "mild")
        answers = broken.answers.dup
        answers.delete("44250-9")
        broken.update_columns(answers: answers)

        get BASE, params: { patient: "1" }, headers: @headers
        assert_response :ok
        ids = JSON.parse(response.body)["entry"].map { |e| e.dig("resource", "id") }
        assert_equal [ "1-#{@gad7.id}" ], ids

        get "#{BASE}/1-#{@phq9.id}", headers: @headers
        assert_response :not_found
        get "#{BASE}/1-#{broken.id}", headers: @headers
        assert_response :not_found
        refute_includes response.body, "valueCoding"
      end

      test "a token without QuestionnaireResponse read scope is refused" do
        teardown_smart_auth
        setup_smart_auth(scopes: "system/Observation.read")

        get BASE, params: { patient: "1" }, headers: @headers
        assert_response :forbidden
        get "#{BASE}/1-#{@phq9.id}", headers: @headers
        assert_response :forbidden
      end

      test "a token bound to patient 2 cannot search or read patient 1's screenings" do
        headers = bound_headers("patient/QuestionnaireResponse.read", patient: "2")

        get BASE, params: { patient: "1" }, headers: headers
        assert_response :forbidden
        get "#{BASE}/1-#{@phq9.id}", headers: headers
        assert_response :forbidden
        refute_includes response.body, "44250-9"
      end

      test "a token bound to patient 1 reads patient 1's screenings" do
        headers = bound_headers("patient/QuestionnaireResponse.read", patient: "1")

        get BASE, params: { patient: "1" }, headers: headers
        assert_response :ok
        assert_equal 2, JSON.parse(response.body)["entry"].size
      end

      test "a Part 2-labelled search is served with the redisclosure notice" do
        results = []
        with_part2_labelled_egress(results) { get BASE, params: { patient: "1" }, headers: @headers }

        refute results.any?(&:nil?), "the filter refused a labelled payload it can notice"
        assert_response :ok
        bundle = JSON.parse(response.body)
        resources = bundle["entry"].map { |e| e["resource"] }
        refute_empty resources
        resources.each { |resource| assert_part2_noticed(resource) }
      end

      test "a Part 2-labelled read is served with the redisclosure notice" do
        results = []
        with_part2_labelled_egress(results) { get "#{BASE}/1-#{@phq9.id}", headers: @headers }

        refute_empty results, "read did not hand a payload to Part2EgressFilter"
        refute results.any?(&:nil?)
        assert_response :ok
        assert_part2_noticed(JSON.parse(response.body))
      end

      test "search withholds the screening when the egress filter cannot clear it" do
        stub_egress_filter(->(_payload) { nil }) { get BASE, params: { patient: "1" }, headers: @headers }

        assert_withheld
      end

      test "read withholds the screening when the egress filter cannot clear it" do
        stub_egress_filter(->(_payload) { nil }) { get "#{BASE}/1-#{@phq9.id}", headers: @headers }

        assert_withheld
      end

      test "a non-canonical patient id serves no screening and discloses none" do
        [ "01", "001", "Patient/01" ].each do |param|
          AuditEvent.delete_all
          get BASE, params: { patient: param }, headers: @headers

          refute_includes response.body, "QuestionnaireResponse\"", "patient=#{param} served a QuestionnaireResponse"
          refute_includes response.body, "Little interest", "patient=#{param} leaked item text"
          refute_includes response.body, "Feeling nervous", "patient=#{param} leaked item text"
          body = JSON.parse(response.body)
          entries = Array(body["entry"]).select { |e| e.dig("resource", "resourceType") == "QuestionnaireResponse" }
          assert_empty entries, "patient=#{param} served #{entries.size} screening(s)"
        end
      end

      test "a canonical search and read are audited against Patient 1" do
        AuditEvent.delete_all
        get BASE, params: { patient: "1" }, headers: @headers
        assert_response :ok
        search = AuditEvent.where(entity_type: "Patient").to_a
        assert_equal [ "1" ], search.map(&:entity_identifier).uniq, "search audit rows: #{search.map { |e| [ e.entity_type, e.entity_identifier ] }.inspect}"

        AuditEvent.delete_all
        get "#{BASE}/1-#{@phq9.id}", headers: @headers
        assert_response :ok
        read = AuditEvent.where(entity_type: "Patient").to_a
        assert_equal [ "1" ], read.map(&:entity_identifier).uniq, "read audit rows: #{read.map { |e| [ e.entity_type, e.entity_identifier ] }.inspect}"
      end

      test "a patient search with an extra id-like parameter is audited against Patient 1, not that value" do
        [ { _id: "zzz" }, { id: "zzz" }, { ien: "zzz" }, { _id: "2-#{@other.id}" } ].each do |extra|
          AuditEvent.delete_all
          get BASE, params: { patient: "1" }.merge(extra), headers: @headers

          entries = Array(JSON.parse(response.body)["entry"]).select { |e| e.dig("resource", "resourceType") == "QuestionnaireResponse" }
          next if entries.empty?

          rows = AuditEvent.all.map { |e| [ e.entity_type, e.entity_identifier ] }
          assert AuditEvent.exists?(entity_type: "Patient", entity_identifier: "1"), "#{extra.inspect}: no Patient/1 audit row: #{rows.inspect}"
          assert_not AuditEvent.exists?(entity_type: "QuestionnaireResponse", entity_identifier: extra.values.first),
                     "#{extra.inspect}: audited the extra value as a QuestionnaireResponse: #{rows.inspect}"
        end
      end

      private

      def create_screening(dfn, key, answers, total:, band:, source: "clinician", administered_by: "99999")
        ScreeningResponse.create!(
          patient_dfn: dfn, encounter_ien: "2090061", instrument_key: key,
          answers: answers, total_score: total, severity_band: band,
          effective_at: Time.utc(2026, 3, 1, 14, 30), source: source, administered_by: administered_by,
          safety_flagged: false
        )
      end

      def read_resource(id)
        get "#{BASE}/#{id}", headers: @headers
        assert_response :ok
        assert_match %r{application/fhir\+json}, response.content_type
        JSON.parse(response.body)
      end

      def assert_items(qr, instrument)
        assert_equal instrument.items.size, qr["item"].size
        qr["item"].each do |item|
          definition = instrument.item_for(item["linkId"])
          assert definition, "unknown linkId #{item['linkId']}"
          assert_equal definition.text, item["text"]
          assert_equal 1, item["answer"].size
          coding = item["answer"].first["valueCoding"]
          assert_equal "http://loinc.org", coding["system"]
          assert coding["code"].present?
          assert coding["display"].present?
        end
      end

      def bound_headers(scopes, patient:)
        app = Doorkeeper::Application.create!(name: "bound", redirect_uri: "https://example.test/callback",
                                              scopes: scopes, confidential: true)
        token = Doorkeeper::AccessToken.create!(application: app, scopes: scopes,
                                                resource_owner_id: patient, expires_in: 3600)
        { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
      end

      def assert_withheld
        assert_response :service_unavailable
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        refute body.key?("entry")
        [ "Little interest", "Feeling nervous", "LA6568-5", "LA6569-3", "44250-9", "69725-0", "linkId" ].each do |leak|
          refute_includes response.body, leak
        end
      end

      def stub_egress_filter(implementation)
        filter = Part2EgressFilter.singleton_class
        original = filter.instance_method(:call)
        filter.define_method(:call, &implementation)
        yield
      ensure
        filter.define_method(:call, original)
      end

      PART2_LABEL = {
        "system" => "http://terminology.hl7.org/CodeSystem/v3-ActCode", "code" => "42CFRPart2"
      }.freeze

      def with_part2_labelled_egress(results, &block)
        real = Part2EgressFilter.singleton_class.instance_method(:call).bind(Part2EgressFilter)
        test = self
        stub_egress_filter(->(payload) {
          result = real.call(test.send(:part2_label, payload))
          results << result
          result
        }, &block)
      end

      def part2_label(resource)
        return resource unless resource.is_a?(Hash)

        symbols = resource.key?(:resourceType)
        key = ->(name) { symbols ? name.to_sym : name }
        label = symbols ? PART2_LABEL.transform_keys(&:to_sym) : PART2_LABEL.dup
        labelled = resource.dup
        meta = labelled[key.("meta")].is_a?(Hash) ? labelled[key.("meta")].dup : {}
        meta[key.("security")] = Array(meta[key.("security")]) + [ label ]
        labelled[key.("meta")] = meta
        if labelled[key.("entry")].is_a?(Array)
          labelled[key.("entry")] = labelled[key.("entry")].map do |entry|
            entry_key = entry.key?(:resource) ? :resource : "resource"
            entry.merge(entry_key => part2_label(entry[entry_key]))
          end
        end
        labelled
      end

      def assert_part2_noticed(resource)
        meta = resource["meta"] || {}
        assert(Array(meta["security"]).any? { |c| c.is_a?(Hash) && c.slice("system", "code") == Part2RedisclosureNotice::REFRAIN },
               "#{resource['resourceType']}/#{resource['id']} lacks the NORDSCLCD refrain")
        assert_includes Array(meta["extension"]),
                        { "url" => Part2RedisclosureNotice::EXTENSION_URL, "valueString" => Part2RedisclosureNotice::TEXT }
      end
    end
  end
end
