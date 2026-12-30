# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # The server's CapabilityStatement, served at /metadata (#574).
      #
      # Built from the router (RoutedCapabilities), failing closed: a route to
      # a controller or action that does not exist declares nothing. Profiles
      # and source prose stay as maps because a route cannot say them.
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
          "Medication" => %w[us-core-medication],
          "Observation" => %w[us-core-vital-signs us-core-observation-lab],
          "Immunization" => %w[us-core-immunization],
          "Procedure" => %w[us-core-procedure],
          "Goal" => %w[us-core-goal],
          "RelatedPerson" => %w[us-core-relatedperson],
          "ServiceRequest" => %w[us-core-servicerequest]
        }.transform_values { |names| names.map { |name| "#{US_CORE}/#{name}" }.freeze }.freeze

        # Where each routed type's data comes from: integrators were told in
        # prose which resources are live and which are not, and this is where
        # a client can read it. A route cannot say it, so it stays a map.
        SOURCES = {
          "Patient" => "RPMS, through rpms-rpc.",
          "Practitioner" => "RPMS, through rpms-rpc.",
          "PractitionerRole" => "RPMS, through rpms-rpc: one role per INSTITUTION the user may sign on to.",
          "Organization" => "RPMS, through rpms-rpc.",
          "Location" => "RPMS, through rpms-rpc.",
          "AllergyIntolerance" =>
            "RPMS, through rpms-rpc, plus a deployment's supplemental allergy provider when one is configured.",
          "Condition" => "The RPMS problem list and the diagnoses on RPMS visits, through rpms-rpc.",
          "MedicationRequest" => "RPMS, through rpms-rpc.",
          "Medication" =>
            "The RPMS pharmacy medication profile, through rpms-rpc: one per order whose RxNorm code RPMS holds.",
          "Observation" =>
            "Vital signs and released lab results from RPMS (ORWLRR INTERIMG), through rpms-rpc, plus a " \
            "deployment's supplemental observation provider when one is configured. Unverified lab results are not listed. " \
            "Text-only lab reports and tests marked pending or canc are not listed.",
          "Encounter" => "RPMS visits, through rpms-rpc.",
          "ServiceRequest" => "RPMS referrals, through rpms-rpc.",
          "Immunization" => "RPMS, through rpms-rpc.",
          "Procedure" => "RPMS, through rpms-rpc.",
          "Goal" =>
            "RPMS patient goals (PATIENT GOALS, BEHOPGAP GETGOAL), through rpms-rpc. " \
            "Of two goals with the same goal number at different facilities, only the later-filed one reaches the engine.",
          "Specimen" => "Released lab specimens from RPMS (ORWLRR INTERIMG), through rpms-rpc.",
          "RelatedPerson" =>
            "The emergency contact and next of kin on the RPMS patient record, through rpms-rpc. " \
            "Read by id only: <dfn>-emergency-contact and <dfn>-next-of-kin.",
          "AuditEvent" => "This server's own audit log.",
          "Measure" => "Measure definitions shipped with the engine.",
          "MeasureReport" => "Not served yet: a search always returns an empty Bundle.",
          "ValueSet" =>
            "ValueSet JSON files the host app contributes (TerminologyService.additional_valueset_paths). " \
            "With IRIS or VSAC terminology configured, search returns an empty Bundle and read returns 404.",
          "CoverageEligibilityRequest" =>
            "Create takes patient_dfn, coverage_type, provider_npi, service_date and purpose as request " \
            "parameters, not a CoverageEligibilityRequest resource, and returns the response the " \
            "configured eligibility adapter gives."
        }.freeze

        # The OperationDefinition for a routed [type, operation]; a routed
        # operation with no entry here is served but not declared.
        OPERATION_DEFINITIONS = {
          %w[ValueSet expand] => "http://hl7.org/fhir/OperationDefinition/ValueSet-expand"
        }.freeze

        def self.call(...) = new(...).to_fhir

        # What /metadata serves right now: each type mapped to the interactions
        # the current backend provides, from RoutedCapabilities. An interaction is kept unless
        # capability_for_fhir_interaction names a capability the current
        # backend does not provide. A type left with no interactions is
        # dropped. Resolved on each call, because the backend can change.
        # SmartDiscovery#scopes_supported reads this same map.
        def self.served_interactions_by_type(route_set = Engine.routes, routed = RoutedCapabilities.call(route_set))
          types = SOURCES.keys.select { |type| routed.key?(type) } | routed.keys
          types.each_with_object({}) do |type, served|
            interactions = routed[type][:interactions].reject { |interaction| interaction_withheld?(type, interaction) }
            served[type] = interactions unless interactions.empty?
          end
        end

        def self.interaction_withheld?(type, interaction)
          capability = BackendRegistry.capability_for_fhir_interaction(type, interaction)
          capability && !BackendRegistry.current.provides?(capability)
        end
        private_class_method :interaction_withheld?

        def initialize(base_url:, token_endpoint:, routes: Engine.routes)
          @base_url = base_url
          @token_endpoint = token_endpoint
          @routes = routes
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
          routed = RoutedCapabilities.call(@routes)
          self.class.served_interactions_by_type(@routes, routed).map do |type, interactions|
            resource(type, interactions, routed.fetch(type)[:operations])
          end
        end

        def resource(type, interactions, operations)
          defined_operations = operations.filter_map do |name|
            definition = OPERATION_DEFINITIONS[[ type, name ]]
            { name: name, definition: definition } if definition
          end
          {
            type: type,
            documentation: SOURCES[type],
            supportedProfile: US_CORE_PROFILES[type],
            interaction: interactions.map { |code| { code: code } },
            operation: defined_operations.presence
          }.compact.merge(SearchCapabilities.resource_capabilities(type))
        end
      end
    end
  end
end
