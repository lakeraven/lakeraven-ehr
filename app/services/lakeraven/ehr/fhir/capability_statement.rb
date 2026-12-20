# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # The server's CapabilityStatement, served at /metadata (#574).
      #
      # Built from an explicit map, not scraped from the router: a route does
      # not say whether an interaction works, and a route can name a controller
      # that does not exist.
      # A map can be wrong too, so the test checks it against the routes and
      # the wire in both directions: a declared capability that does not work
      # fails, and a routed one that is not declared fails.
      #
      # Search parameters come from SearchCapabilities, which is also what
      # FHIRSearchBundle enforces, so there is one list of them, not two.
      #
      # The security element comes from SmartDiscovery, which also builds
      # .well-known/smart-configuration, so the two name the same endpoints.
      # It names no scopes: smart-configuration lists them, and its per-type
      # scopes are the interactions served_interactions_by_type returns, so
      # the two documents cannot disagree.
      class CapabilityStatement
        FHIR_VERSION = "4.0.1"
        US_CORE_IG = "http://hl7.org/fhir/us/core/ImplementationGuide/hl7.fhir.us.core|6.1.0"
        US_CORE = "http://hl7.org/fhir/us/core/StructureDefinition"

        # US Core 6.1.0 profiles, declared only for a type whose served output
        # the HL7 validator passes with no errors. test/us_core/validate.rb (the
        # "US Core" CI job) checks what the engine serves against every profile
        # declared here and fails on an error; a type joins this list when its
        # output validates, never before. The others are listed in that job's
        # report with their errors.
        US_CORE_PROFILES = {
          "Patient" => %w[us-core-patient],
          "Practitioner" => %w[us-core-practitioner],
          "Location" => %w[us-core-location],
          "AllergyIntolerance" => %w[us-core-allergyintolerance],
          "Condition" => %w[us-core-condition-problems-health-concerns us-core-condition-encounter-diagnosis],
          "Encounter" => %w[us-core-encounter],
          "MedicationRequest" => %w[us-core-medicationrequest],
          "Observation" => %w[us-core-vital-signs],
          "Immunization" => %w[us-core-immunization],
          "Procedure" => %w[us-core-procedure],
          "Provenance" => %w[us-core-provenance],
          "ServiceRequest" => %w[us-core-servicerequest]
        }.transform_values { |names| names.map { |name| "#{US_CORE}/#{name}" }.freeze }.freeze

        # What each routed type supports, and where its data comes from:
        # integrators were told in prose which resources are live and which
        # are not, and this is where a client can read it.
        RESOURCES = {
          "Patient" => { interactions: %w[read search-type], source: "RPMS, through rpms-rpc." },
          "Practitioner" => { interactions: %w[read search-type], source: "RPMS, through rpms-rpc." },
          "Organization" => { interactions: %w[read], source: "RPMS, through rpms-rpc." },
          "Location" => { interactions: %w[read search-type], source: "RPMS, through rpms-rpc." },
          "AllergyIntolerance" => {
            interactions: %w[read search-type],
            source: "RPMS, through rpms-rpc, plus a deployment's supplemental allergy provider when one is configured."
          },
          "Condition" => {
            interactions: %w[read search-type],
            source: "The RPMS problem list and the diagnoses on RPMS visits, through rpms-rpc."
          },
          "MedicationRequest" => { interactions: %w[read search-type], source: "RPMS, through rpms-rpc." },
          "Observation" => {
            interactions: %w[read search-type],
            source: "Vital signs from RPMS, through rpms-rpc, plus a deployment's supplemental observation provider " \
                    "when one is configured."
          },
          "Encounter" => { interactions: %w[read search-type], source: "RPMS visits, through rpms-rpc." },
          "ServiceRequest" => { interactions: %w[read search-type], source: "RPMS referrals, through rpms-rpc." },
          "Immunization" => { interactions: %w[read search-type], source: "RPMS, through rpms-rpc." },
          "Procedure" => { interactions: %w[read search-type], source: "RPMS, through rpms-rpc." },
          "Provenance" => {
            interactions: %w[read],
            source: "Derived from RPMS procedure records. The author and the recorded date are stated unknown " \
                    "(data-absent-reason) until RPMS supplies them."
          },
          "AuditEvent" => { interactions: %w[read search-type], source: "This server's own audit log." },
          "Measure" => { interactions: %w[search-type], source: "Measure definitions shipped with the engine." },
          "MeasureReport" => {
            interactions: %w[search-type], source: "Not served yet: a search always returns an empty Bundle."
          },
          "ValueSet" => {
            interactions: %w[read search-type],
            source: "ValueSet JSON files the host app contributes (TerminologyService.additional_valueset_paths). " \
                    "With IRIS or VSAC terminology configured, search returns an empty Bundle and read returns 404.",
            operations: [ { name: "expand", definition: "http://hl7.org/fhir/OperationDefinition/ValueSet-expand" } ]
          },
          "CoverageEligibilityRequest" => {
            interactions: %w[create],
            source: "Create takes patient_dfn, coverage_type, provider_npi, service_date and purpose as request " \
                    "parameters, not a CoverageEligibilityRequest resource, and returns the response the " \
                    "configured eligibility adapter gives."
          }
        }.freeze

        def self.call(...) = new(...).to_fhir

        # What /metadata serves right now: each type mapped to the interactions
        # the current backend provides. RESOURCES stays the list of what the
        # engine can serve. An interaction is kept unless
        # capability_for_fhir_interaction names a capability the current
        # backend does not provide. A type left with no interactions is
        # dropped. Resolved on each call, because the backend can change.
        # SmartDiscovery#scopes_supported reads this same map.
        def self.served_interactions_by_type
          RESOURCES.each_with_object({}) do |(type, declaration), served|
            interactions = declaration[:interactions].reject { |interaction| interaction_withheld?(type, interaction) }
            served[type] = interactions unless interactions.empty?
          end
        end

        def self.interaction_withheld?(type, interaction)
          capability = BackendRegistry.capability_for_fhir_interaction(type, interaction)
          capability && !BackendRegistry.current.provides?(capability)
        end
        private_class_method :interaction_withheld?

        def initialize(base_url:, token_endpoint:)
          @base_url = base_url
          @token_endpoint = token_endpoint
        end

        def to_fhir
          {
            resourceType: "CapabilityStatement",
            # The publication state of this document, not a claim about the
            # data.
            status: "active",
            date: Date.current.iso8601,
            kind: "instance",
            software: { name: "Lakeraven EHR", version: Lakeraven::EHR::VERSION },
            implementation: { description: implementation_description, url: @base_url },
            fhirVersion: FHIR_VERSION,
            implementationGuide: [ US_CORE_IG ],
            format: %w[json application/fhir+json],
            rest: [ {
              mode: "server",
              security: security,
              resource: served_resources,
              searchParam: SearchCapabilities.rest_search_params
            } ]
          }
        end

        private

        # The engine cannot tell synthetic records from real ones on a live
        # RPMS, so it says so only when it knows: a connection that says it is
        # a stand-in for RPMS serves nothing but invented records.
        def implementation_description
          description = "Lakeraven EHR FHIR API over RPMS."
          return description unless stand_in_backend?

          "#{description} This instance serves a synthetic dataset from an in-process mock " \
            "of RPMS: invented records, no real patient data."
        end

        # No rpms-rpc client answers stand_in?. The engine's own stand-in for
        # RPMS does (test/support/rpms_stand_in.rb, used by the tests and the
        # dummy app's local demo).
        def stand_in_backend?
          client = BackendRegistry.current.client
          client.respond_to?(:stand_in?) && client.stand_in? == true
        end

        def security
          SmartDiscovery.new(token_endpoint: @token_endpoint).security
        end

        def served_resources
          self.class.served_interactions_by_type.map do |type, interactions|
            resource(type, RESOURCES.fetch(type).merge(interactions: interactions))
          end
        end

        def resource(type, declaration)
          {
            type: type,
            documentation: declaration[:source],
            supportedProfile: US_CORE_PROFILES[type],
            interaction: declaration[:interactions].map { |code| { code: code } },
            operation: declaration[:operations]
          }.compact.merge(SearchCapabilities.resource_capabilities(type))
        end
      end
    end
  end
end
