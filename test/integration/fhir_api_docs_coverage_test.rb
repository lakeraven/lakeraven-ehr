# frozen_string_literal: true

require "test_helper"

# #1042: docs/fhir-api.md must mention everything discovery advertises.
module Lakeraven
  module EHR
    class FhirApiDocsCoverageTest < ActionDispatch::IntegrationTest
      include IhsFeatureAvailabilityTestHelper

      ENGINE = "/lakeraven-ehr"
      DOCS = File.expand_path("../../docs/fhir-api.md", __dir__)
      SCOPE_CONTINUE = /[A-Za-z0-9.*\/_-]/

      setup do
        @saved_options = Rails.application.config.x.lakeraven_ehr
        options = ActiveSupport::OrderedOptions.new
        options[:open_disclosure_surfaces] = %i[fhir_api]
        Rails.application.config.x.lakeraven_ehr = options
      end

      teardown do
        Rails.application.config.x.lakeraven_ehr = @saved_options
        teardown_restricted_backend
      end

      test "fhir-api.md documents every scope, endpoint, resource type and operation discovery advertises" do
        with_restricted_backend(capabilities: BackendRegistry::CAPABILITIES) do
          page = File.read(DOCS)
          scopes, endpoints, types, operations = discovery_from_wire!

          missing = []
          scopes.each { |item| missing << "scope #{item}" unless docs_mention_scope?(page, item) }
          endpoints.each { |item| missing << "endpoint #{item}" unless docs_mention_endpoint?(page, item) }
          types.each { |item| missing << "resource #{item}" unless docs_mention_resource?(page, item) }
          operations.each { |item| missing << "operation #{item}" unless docs_mention_operation?(page, item) }

          assert_empty missing, "docs/fhir-api.md missing:\n#{missing.join("\n")}"
        end
      end

      test "mention matchers reject substring impostors and a page with one item removed" do
        refute docs_mention_scope?("system/Patient.rs", "system/Patient.r")
        page = "scopes: system/Patient.rs and system/Observation.rs"
        refute docs_mention_scope?(page.sub("system/Patient.rs", ""), "system/Patient.rs")
        refute docs_mention_resource?("only `MedicationRequest`", "Medication")
        refute docs_mention_endpoint?("`/oauth/tokenize`", "/oauth/token")
        refute docs_mention_operation?("ValueSet-expand", "expand")
      end

      private

      def docs_mention_scope?(page, scope)
        idx = page.index(scope)
        return false unless idx

        before_ok = idx.zero? || page[idx - 1] !~ SCOPE_CONTINUE
        after_at = idx + scope.length
        after_ok = after_at >= page.length || page[after_at] !~ SCOPE_CONTINUE
        before_ok && after_ok
      end

      def docs_mention_resource?(page, type)
        return true if page.include?("`#{type}`")

        page.match?(%r{/#{Regexp.escape(type)}(?![A-Za-z])})
      end

      def docs_mention_endpoint?(page, path)
        return true if page.include?("`#{path}`")

        page.match?(%r{#{Regexp.escape(path)}(?![A-Za-z0-9_./-])})
      end

      def docs_mention_operation?(page, name)
        bare = name.start_with?("$") ? name.delete_prefix("$") : name
        dollar = "$#{bare}"
        return true if page.include?("`#{bare}`") || page.include?("`#{dollar}`")

        page.match?(/(?<![A-Za-z0-9_$])#{Regexp.escape(dollar)}(?![A-Za-z0-9])/)
      end

      def discovery_from_wire!
        get "#{ENGINE}/metadata"
        assert_response :ok
        resources = JSON.parse(response.body).dig("rest", 0, "resource") || []
        types = resources.map { |entry| entry["type"] }.uniq.sort
        operations = resources.flat_map { |entry| Array(entry["operation"]).map { |op| op["name"] } }.uniq.sort

        get "#{ENGINE}/.well-known/smart-configuration"
        assert_response :ok
        smart = JSON.parse(response.body)
        scopes = smart.fetch("scopes_supported").sort
        endpoints = smart.select { |key, value| key.end_with?("_endpoint") && value.is_a?(String) }
          .map { |_, url| URI(url).path.delete_prefix(ENGINE) }.uniq.sort

        assert_not_empty scopes, "scopes_supported must not be empty"
        assert_not_empty endpoints, "smart-configuration *_endpoint URLs must not be empty"
        assert_not_empty types, "metadata rest.resource types must not be empty"
        assert_not_empty operations, "metadata rest.resource operations must not be empty"

        [ scopes, endpoints, types, operations ]
      end
    end
  end
end
