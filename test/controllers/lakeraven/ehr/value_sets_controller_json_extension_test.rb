# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ValueSetsControllerJsonExtensionTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      OID = "2.16.840.1.113883.3.464.1003.103.12.1001"
      DOTTED_SLUG = "gpra.v1"
      GPRA_PREFIX_ID = "gpra"

      setup do
        setup_smart_auth
        @original_paths = TerminologyService.additional_valueset_paths
        @original_terminology_backend = ENV["TERMINOLOGY_BACKEND"]
        @original_iris = ENV["IRIS_TERMINOLOGY_URL"]
        @original_umls = ENV["UMLS_API_KEY"]
        ENV["TERMINOLOGY_BACKEND"] = nil
        ENV["UMLS_API_KEY"] = nil
        ENV["IRIS_TERMINOLOGY_URL"] = nil
        Terminology::AdapterFactory.reset_registrations!

        @extra_dir = Dir.mktmpdir("lakeraven-json-ext-valuesets")
        write_valueset(@extra_dir, OID, "Synthetic OID ValueSet", code: "OID-SYN-1")
        write_valueset(@extra_dir, DOTTED_SLUG, "Synthetic dotted slug ValueSet", code: "DOT-SYN-1")
        write_valueset(@extra_dir, GPRA_PREFIX_ID, "Distinct gpra prefix ValueSet", code: "GPRA-SYN-1")
        TerminologyService.additional_valueset_paths = [ @extra_dir ]
      end

      teardown do
        teardown_smart_auth
        TerminologyService.additional_valueset_paths = @original_paths
        ENV["TERMINOLOGY_BACKEND"] = @original_terminology_backend
        ENV["IRIS_TERMINOLOGY_URL"] = @original_iris
        ENV["UMLS_API_KEY"] = @original_umls
        Terminology::AdapterFactory.reset_registrations!
        FileUtils.remove_entry(@extra_dir) if @extra_dir
      end

      test "GET ValueSet.json returns 200 searchset Bundle with FHIR JSON content type" do
        get "/lakeraven-ehr/ValueSet.json", headers: @headers
        assert_response :ok, response.body
        assert_equal "application/fhir+json", response.media_type
        body = JSON.parse(response.body)
        assert_equal "Bundle", body["resourceType"]
        assert_equal "searchset", body["type"]
      end

      test "GET ValueSet show with .json extension returns ValueSet whose id omits .json" do
        get "/lakeraven-ehr/ValueSet/#{DOTTED_SLUG}.json", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        assert_equal "ValueSet", body["resourceType"]
        assert_equal DOTTED_SLUG, body["id"]
        assert_equal "Synthetic dotted slug ValueSet", body["title"]
      end

      test "GET ValueSet expand with .json extension returns expansion for the bare id" do
        get "/lakeraven-ehr/ValueSet/#{DOTTED_SLUG}/$expand.json", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        assert_equal "ValueSet", body["resourceType"]
        codes = body.dig("expansion", "contains")&.map { |row| row["code"] } || []
        assert_includes codes, "DOT-SYN-1"
      end

      test "GET ValueSet show for OID id without .json extension returns 200 ValueSet" do
        get "/lakeraven-ehr/ValueSet/#{OID}", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        assert_equal OID, body["id"]
      end

      test "GET ValueSet show for OID with .json extension returns 200 ValueSet" do
        get "/lakeraven-ehr/ValueSet/#{OID}.json", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        assert_equal OID, body["id"]
      end

      test "GET ValueSet expand for dotted id without .json extension returns expansion codes" do
        get "/lakeraven-ehr/ValueSet/#{DOTTED_SLUG}/$expand", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        codes = body.dig("expansion", "contains")&.map { |row| row["code"] } || []
        assert_includes codes, "DOT-SYN-1"
      end

      test "GET ValueSet expand for OID with .json extension returns expansion codes" do
        get "/lakeraven-ehr/ValueSet/#{OID}/$expand.json", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        codes = body.dig("expansion", "contains")&.map { |row| row["code"] } || []
        assert_includes codes, "OID-SYN-1"
      end

      test "GET ValueSet show for dotted id does not resolve to a shorter id before the dot" do
        get "/lakeraven-ehr/ValueSet/#{DOTTED_SLUG}", headers: @headers
        assert_response :ok, response.body
        body = JSON.parse(response.body)
        assert_equal DOTTED_SLUG, body["id"]
        refute_equal GPRA_PREFIX_ID, body["id"]
        assert_equal "Synthetic dotted slug ValueSet", body["title"]
      end

      private

      def write_valueset(directory, id, title, code:)
        File.write(
          File.join(directory, "#{id}.json"),
          {
            resourceType: "ValueSet",
            id: id,
            title: title,
            status: "active",
            compose: {
              include: [
                {
                  system: "http://example.com/synthetic-json-ext",
                  concept: [ { code: code, display: "Synthetic code #{code}" } ]
                }
              ]
            }
          }.to_json
        )
      end
    end
  end
end
