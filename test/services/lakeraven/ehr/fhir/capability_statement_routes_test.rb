# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class CapabilityStatementRoutesTest < ActiveSupport::TestCase
        def render_for(&block)
          set = ActionDispatch::Routing::RouteSet.new
          set.draw { scope(module: "lakeraven/ehr") { instance_exec(&block) } }
          CapabilityStatement.call(
            base_url: "https://ehr.test.example/fhir", token_endpoint: "https://ehr.test.example/oauth/token",
            routes: set
          )
        end

        test "only routed types are declared, with profile, search and documentation" do
          statement = render_for { resources :patients, path: "Patient", only: %i[index show], param: :dfn }
          resources = statement[:rest][0][:resource]

          assert_equal 1, resources.size
          entry = resources.first
          assert_equal "Patient", entry[:type]
          assert_equal %w[read search-type], entry[:interaction].map { |i| i[:code] }
          assert_equal [ "http://hl7.org/fhir/us/core/StructureDefinition/us-core-patient" ], entry[:supportedProfile]
          assert_not_empty entry[:searchParam]
          assert_equal CapabilityStatement::SOURCES["Patient"], entry[:documentation]
          assert_equal Array(SearchCapabilities.resource_capabilities("Patient")[:searchRevInclude]),
                       Array(entry[:searchRevInclude])
        end

        test "a routed operation is declared with its definition, an undefined one is not" do
          statement = render_for do
            resources :value_sets, path: "ValueSet", only: %i[index] do
              member { get "$expand", action: :expand }
            end
            post "Measure/$import", to: "measures#import"
          end
          resources = statement[:rest][0][:resource]

          assert_equal %w[ValueSet], resources.map { |r| r[:type] }
          assert_equal [ { name: "expand", definition: "http://hl7.org/fhir/OperationDefinition/ValueSet-expand" } ],
                       resources.first[:operation]
        end

        test "a type with interactions but no declarable operation has no operation key" do
          statement = render_for do
            resources :measures, path: "Measure", only: %i[index]
            post "Measure/$import", to: "measures#import"
          end
          entry = statement[:rest][0][:resource].first

          assert_equal "Measure", entry[:type]
          assert_not entry.key?(:operation)
        end
      end
    end
  end
end
