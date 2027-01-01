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
        TYPE_START = /\A[A-Z]/
        INTERACTION_ORDER = %w[read search-type create].freeze

        def self.call(route_set = Engine.routes) = new(route_set).call

        # "<VERB> <path>" for each implemented FHIR route the classifier
        # cannot place, so a new route shape fails a test instead of being
        # silently left out of /metadata.
        def self.unclassified(route_set = Engine.routes) = new(route_set).unclassified

        def initialize(route_set)
          @route_set = route_set
        end

        def call
          found = Hash.new { |hash, type| hash[type] = { interactions: [], operations: [] } }
          each_classified do |_route, type, kind, value|
            next unless kind

            found[type][kind == :operation ? :operations : :interactions] << value
          end
          found.transform_values { |caps|
            { interactions: INTERACTION_ORDER & caps[:interactions], operations: caps[:operations].uniq }
          }.reject { |_type, caps| caps.values.all?(&:empty?) }
        end

        def unclassified
          list = []
          each_classified { |route, _type, kind, _value| list << "#{route.verb} #{path(route)}" unless kind }
          list
        end

        private

        # Yields [route, type, kind, value] for each implemented route whose
        # first segment looks like a FHIR type; kind is nil when unclassifiable.
        def each_classified
          @route_set.routes.each do |route|
            type, *rest = path(route).split("/").reject(&:empty?)
            next unless type&.match?(TYPE_START) && implemented?(route)

            kind, value = classify(route.verb, type, rest)
            yield route, type, kind, value
          end
        end

        def path(route) = route.path.spec.to_s.delete_suffix("(.:format)")

        def implemented?(route)
          controller = "#{route.defaults[:controller]}_controller".camelize.safe_constantize
          controller.respond_to?(:action_methods) && controller.action_methods.include?(route.defaults[:action])
        end

        # [kind, value] for the shapes the CapabilityStatement can say, else nil.
        def classify(verb, type, rest)
          return unless type.match?(TYPE) && verb.match?(/\A[A-Z]+\z/)

          operation = rest.find { |segment| segment.start_with?("$") }
          if operation then [ :operation, operation.delete_prefix("$") ]
          elsif verb == "GET" && rest.empty? then [ :interaction, "search-type" ]
          elsif verb == "GET" && rest.one? && rest.first.start_with?(":") then [ :interaction, "read" ]
          elsif verb == "POST" && rest.empty? then [ :interaction, "create" ]
          end
        end
      end
    end
  end
end
