# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # What the router serves, by FHIR type: { type => { interactions:, operations: } }.
      #
      # A route counts only when its controller class exists and defines the
      # routed action, so a route to a missing controller or action declares
      # nothing. A type with no counted route is absent.
      class RoutedCapabilities
        TYPE = /\A[A-Z][A-Za-z]+\z/
        INTERACTION_ORDER = %w[read search-type create].freeze

        def self.call(route_set = Engine.routes) = new(route_set).call

        def initialize(route_set)
          @route_set = route_set
        end

        def call
          found = Hash.new { |hash, type| hash[type] = { interactions: [], operations: [] } }
          @route_set.routes.each do |route|
            type, *rest = segments(route)
            next unless type&.match?(TYPE) && implemented?(route)

            record(found[type], route.verb, rest)
          end
          found.transform_values { |caps|
            { interactions: INTERACTION_ORDER & caps[:interactions], operations: caps[:operations].uniq }
          }.reject { |_type, caps| caps.values.all?(&:empty?) }
        end

        private

        def segments(route)
          route.path.spec.to_s.delete_suffix("(.:format)").split("/").reject(&:empty?)
        end

        def implemented?(route)
          controller = "#{route.defaults[:controller]}_controller".camelize.safe_constantize
          controller.respond_to?(:action_methods) && controller.action_methods.include?(route.defaults[:action])
        end

        def record(caps, verb, rest)
          operation = rest.find { |segment| segment.start_with?("$") }
          if operation
            caps[:operations] << operation.delete_prefix("$")
          elsif verb == "GET" && rest.empty?
            caps[:interactions] << "search-type"
          elsif verb == "GET" && rest.one?
            caps[:interactions] << "read"
          elsif verb == "POST" && rest.empty?
            caps[:interactions] << "create"
          end
        end
      end
    end
  end
end
