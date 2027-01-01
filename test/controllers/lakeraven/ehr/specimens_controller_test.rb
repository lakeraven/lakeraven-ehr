# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # FHIR Specimen, served from RPMS's released lab results (#1024):
    # RpmsRpc::Lab.results (ORWLRR INTERIMG) through LabGateway.released_results.
    # RPMS names a specimen and its accession and says nothing else, so the
    # resource carries those and invents nothing.
    class SpecimensControllerTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      def self.row(collected:, specimen: "SERUM", accession: nil, released: true)
        { area: "CH", collected_at: collected, specimen_ien: specimen && 72, specimen: specimen,
          accession: accession, provider: "PROVIDER,TEST",
          tests: [ { test_ien: 175, name: "GLUCOSE", value: "90", flag: nil, units: "mg/dL", range: "70-110", loinc: "2345-7" } ],
          text: [], released_at: released ? collected + 6.hours : nil, status: released ? :final : :pending }
      end

      BLOOD = row(collected: Time.new(2026, 11, 2, 8, 0), specimen: "BLOOD", accession: "CH 1201 4")
      SERUM = row(collected: Time.new(2026, 10, 1, 8, 30))
      URINE = row(collected: Time.new(2026, 10, 1, 8, 30), specimen: "URINE")
      OLD = row(collected: Time.new(1985, 6, 3, 9, 0), specimen: "PLASMA", accession: "CH 0603 1")

      setup do
        setup_smart_auth
        @rows = [ BLOOD, SERUM, URINE, OLD ]
        answer(@rows)
      end

      teardown { teardown_smart_auth }

      # RpmsRpc::Lab.results answers what was collected in the asked range.
      def answer(rows)
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) do |_dfn, from:, to: Date.today|
          rows.select { |r| r[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
        end
      end

      def search(params = { patient: "1" }, headers: @headers)
        get "/lakeraven-ehr/Specimen", params: params, headers: headers
        parse
      end

      def parse
        JSON.parse(response.body)
      rescue JSON::ParserError
        {}
      end

      def specimens(params = { patient: "1" })
        bundle = search(params)
        assert_response :ok, "Specimen search: #{response.status}"
        assert_equal "searchset", bundle["type"]
        bundle.fetch("entry", []).map { |e| e["resource"] }
      end

      test "search serves one Specimen per released specimen, as FHIR JSON" do
        resources = specimens
        assert_equal "application/fhir+json", response.media_type
        assert_equal 4, resources.size
        resources.each do |r|
          assert_equal "Specimen", r["resourceType"]
          assert_equal "Patient/1", r.dig("subject", "reference")
        end
      end

      test "a pending specimen is not served" do
        answer([ BLOOD, self.class.row(collected: Time.new(2026, 11, 20, 8, 0), specimen: "PLASMA", released: false),
                 self.class.row(collected: Time.new(2026, 11, 21, 8, 0), specimen: "STOOL").merge(released_at: nil) ])
        assert_equal %w[BLOOD], specimens.map { |r| r.dig("type", "text") }
      end

      test "type is RPMS's specimen name with no invented coding, and status is absent" do
        blood = specimens.find { |r| r.dig("type", "text") == "BLOOD" }
        assert_equal({ "text" => "BLOOD" }, blood["type"])
        specimens.each { |r| refute r.key?("status"), "RPMS does not say a specimen is available" }
      end

      test "a specimen RPMS gives no name has no type" do
        answer([ self.class.row(collected: Time.new(2026, 11, 2, 8, 0), specimen: nil) ])
        resources = specimens
        assert_equal 1, resources.size
        refute resources.first.key?("type")
      end

      test "the accession is served when RPMS has one, and omitted when it has none" do
        by_type = specimens.index_by { |r| r.dig("type", "text") }
        assert_equal "CH 1201 4", by_type["BLOOD"].dig("accessionIdentifier", "value")
        refute by_type["SERUM"].key?("accessionIdentifier")
      end

      test "collection.collectedDateTime is the collection time, or the date when RPMS has only a date" do
        by_type = specimens.index_by { |r| r.dig("type", "text") }
        assert_equal Time.new(2026, 11, 2, 8, 0).iso8601, Time.iso8601(by_type["BLOOD"].dig("collection", "collectedDateTime")).iso8601
        answer([ self.class.row(collected: Date.new(2026, 9, 9), specimen: "SWAB") ])
        assert_equal "2026-09-09", specimens.first.dig("collection", "collectedDateTime")
      end

      test "the search reaches back past any recent window" do
        assert_includes specimens.map { |r| r.dig("type", "text") }, "PLASMA"
        from = RpmsStandIn.calls(RpmsRpc::Lab, :results).last[:kwargs][:from]
        assert_operator from.to_date, :<=, Date.new(1900, 1, 1)
      end

      test "ids are <dfn>-<record>, valid FHIR ids, and unique even for two accession-less specimens at one minute" do
        ids = specimens.map { |r| r["id"] }
        assert_equal ids.uniq, ids
        ids.each do |id|
          assert_match(/\A1-/, id)
          assert_match(/\A[A-Za-z0-9\-.]{1,64}\z/, id)
        end
      end

      test "a specimen keeps its id when a newer specimen is added in front of it" do
        before = specimens.to_h { |r| [ r.dig("type", "text"), r["id"] ] }
        answer([ self.class.row(collected: Time.new(2026, 12, 1, 8, 0), specimen: "CSF", accession: "CH 1301 2") ] + @rows)
        after = specimens.to_h { |r| [ r.dig("type", "text"), r["id"] ] }
        assert_equal before, after.slice(*before.keys)
        assert_equal 5, after.size
      end

      test "read returns the Specimen a search served" do
        served = specimens.find { |r| r.dig("type", "text") == "URINE" }
        get "/lakeraven-ehr/Specimen/#{served['id']}", headers: @headers
        assert_response :ok
        assert_equal served, parse
      end

      test "read of another patient's id, an unknown record or a malformed id is a 404 OperationOutcome" do
        id = specimens.first["id"]
        [ id.sub(/\A1-/, "2-"), "1-no-such-record", "garbage" ].each do |bad|
          get "/lakeraven-ehr/Specimen/#{bad}", headers: @headers
          assert_response :not_found, bad
          assert_equal "OperationOutcome", parse["resourceType"]
        end
      end

      test "_id search returns just that specimen" do
        all = specimens
        id = all.last["id"]
        assert_equal [ id ], specimens({ _id: id }).map { |r| r["id"] }
        assert_operator all.size, :>, 1
      end

      test "search without patient or _id is 400, without a token 401, and Patient/1 is accepted" do
        search({})
        assert_response :bad_request
        assert_equal "OperationOutcome", parse["resourceType"]
        get "/lakeraven-ehr/Specimen", params: { patient: "1" }
        assert_response :unauthorized
        assert_equal 4, specimens({ patient: "Patient/1" }).size
      end

      test "a token bound to patient 2 cannot read patient 1's specimens" do
        setup_smart_auth(scopes: "patient/Specimen.read")
        token = Doorkeeper::AccessToken.create!(application: @oauth_app, scopes: "patient/Specimen.read",
                                                expires_in: 3600, resource_owner_id: "2")
        headers = { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
        search({ patient: "1" }, headers: headers)
        assert_response :forbidden
        get "/lakeraven-ehr/Specimen/1-anything", headers: headers
        assert_response :forbidden
      end

      test "a broker error is not an empty bundle" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) { |*, **| raise ::RpmsRpc::Client::RpcError, "ORWLRR INTERIMG failed" }
        get "/lakeraven-ehr/Specimen", params: { patient: "1" }, headers: @headers
        assert_response :service_unavailable
        refute_includes response.body, "searchset"
      end

      test "a request with no RPMS identity is the 503 every other FHIR type answers" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) { |*, **| raise ::RpmsRpc::NotConfiguredError, "no connection" }
        get "/lakeraven-ehr/Specimen", params: { patient: "1" }, headers: @headers
        assert_response :service_unavailable
        outcome = parse
        assert_equal "OperationOutcome", outcome["resourceType"]
        assert_equal "This request has no RPMS connection of its own.", outcome.dig("issue", 0, "diagnostics")
      end

      test "an RPMS refusal is a 403 OperationOutcome that never carries the refusal's message" do
        RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) { |*, **| raise ::RpmsRpc::Client::RpcRefusedError, "BROKER-DETAIL-XYZZY" }
        get "/lakeraven-ehr/Specimen", params: { patient: "1" }, headers: @headers
        assert_response :forbidden
        outcome = parse
        assert_equal "OperationOutcome", outcome["resourceType"]
        assert_equal "forbidden", outcome.dig("issue", 0, "code")
        refute_includes response.body, "BROKER-DETAIL-XYZZY"
        refute_includes response.body, "searchset"
      end

      test "a non-canonical patient id is never a 500" do
        get "/lakeraven-ehr/Specimen", params: { patient: "01" }, headers: @headers
        refute_equal 500, response.status, "patient=01 answered 500"
        # The compartment check compares ids exactly ("01" is not "1" for a token bound to patient 1),
        # so "01" is answered as an id that names no patient, never as patient 1's specimens.
        get "/lakeraven-ehr/Specimen", params: { patient: "no-such-patient" }, headers: @headers
        unknown = response.status
        get "/lakeraven-ehr/Specimen", params: { patient: "01" }, headers: @headers
        assert_equal unknown, response.status
        refute_includes response.body, "searchset" unless unknown == 200
      end

      test "two released rows identical in every field get distinct ids that are stable across reads" do
        twin = self.class.row(collected: Time.new(2026, 11, 3, 9, 0), specimen: "SERUM")
        answer([ twin, twin.dup ])
        first = specimens.map { |r| r["id"] }
        assert_equal 2, first.size
        assert_equal first.uniq, first
        assert_equal first, specimens.map { |r| r["id"] }
      end

      test "the read asks RPMS up to the site's today, not the app host's" do
        site_now = Time.new(2031, 1, 2, 20, 0)
        previous = SiteTime.reader
        SiteTime.reader = -> { site_now }
        SiteTime.reset
        begin
          specimens
          to = RpmsStandIn.calls(RpmsRpc::Lab, :results).last[:kwargs][:to]
          assert_equal site_now.to_date, to.to_date
        ensure
          SiteTime.reader = previous
          SiteTime.reset
        end
      end

      test "metadata declares Specimen read and search-type with _id and patient, a source, and no US Core profile" do
        get "/lakeraven-ehr/metadata"
        resource = parse.dig("rest", 0, "resource").find { |r| r["type"] == "Specimen" }
        assert resource, "Specimen is declared"
        assert_equal %w[read search-type], resource["interaction"].map { |i| i["code"] }.sort
        assert_equal %w[_id patient], resource["searchParam"].map { |p| p["name"] }.sort - %w[_sort]
        assert_equal FHIR::CapabilityStatement::SOURCES["Specimen"], resource["documentation"]
        assert_predicate resource["documentation"], :present?
        refute resource.key?("supportedProfile")
      end

      test "the chart read grant includes Specimen, described as lab specimens" do
        assert_includes SessionScopePolicy::CHART_READ_TYPES, "Specimen"
        assert_equal "See patients' lab specimens", ScopeDescription.for("user/Specimen.rs")
      end
    end
  end
end
