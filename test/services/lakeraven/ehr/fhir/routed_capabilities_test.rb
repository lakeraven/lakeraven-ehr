# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class RoutedCapabilitiesTest < ActiveSupport::TestCase
        def routes_for(&block)
          ActionDispatch::Routing::RouteSet.new.tap do |set|
            set.draw { scope(module: "lakeraven/ehr") { instance_exec(&block) } }
          end
        end

        test "a show route is read only" do
          set = routes_for { resources :patients, path: "Patient", only: %i[show], param: :dfn }

          assert_equal({ "Patient" => { interactions: %w[read], operations: [] } }, RoutedCapabilities.call(set))
        end

        test "a route naming a missing action is not declared" do
          set = routes_for { resources :organizations, path: "Organization", only: %i[index show], param: :ien }

          assert_equal({ "Organization" => { interactions: %w[read], operations: [] } }, RoutedCapabilities.call(set))
        end

        test "an index route with a $ operation" do
          set = routes_for do
            resources :value_sets, path: "ValueSet", only: %i[index] do
              member { get "$expand", action: :expand }
            end
          end

          assert_equal({ "ValueSet" => { interactions: %w[search-type], operations: %w[expand] } },
                       RoutedCapabilities.call(set))
        end

        test "an operation-only route has no interactions" do
          set = routes_for { post "Measure/$import", to: "measures#import" }

          assert_equal({ "Measure" => { interactions: [], operations: %w[import] } }, RoutedCapabilities.call(set))
        end

        test "a route to a missing controller is absent" do
          set = routes_for { resources :no_such_things, path: "Basic", only: %i[index] }

          assert_equal({}, RoutedCapabilities.call(set))
        end

        test "non-FHIR routes are ignored" do
          set = routes_for do
            get "metadata", to: "capability_statements#show"
            resources :exports, only: %i[create]
          end

          assert_equal({}, RoutedCapabilities.call(set))
        end

        test "the real routes and SOURCES name the same types" do
          routed = RoutedCapabilities.call(Engine.routes)

          assert_equal CapabilityStatement::SOURCES.keys.sort, routed.keys.sort
        end

        test "every routed operation is defined and every definition is routed" do
          routed = RoutedCapabilities.call(Engine.routes)
          pairs = routed.flat_map { |type, caps| caps[:operations].map { |op| [ type, op ] } }

          undefined = pairs - CapabilityStatement::OPERATION_DEFINITIONS.keys
          assert_equal [ %w[Measure import] ], undefined
          assert_empty CapabilityStatement::OPERATION_DEFINITIONS.keys - pairs
        end
      end
    end
  end
end
