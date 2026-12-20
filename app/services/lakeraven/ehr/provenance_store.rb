# frozen_string_literal: true

module Lakeraven
  module EHR
    # In-memory provenance store for ValueSetAuditService and FHIR _revinclude.
    # Replaces ActiveRecord Provenance scopes with plain Ruby collections.
    class ProvenanceStore
      def initialize
        @records = []
      end

      def self.instance
        @instance ||= new
      end

      def self.reset_instance!
        @instance = new
      end

      # The Provenance of each resource served for a patient (#1017), derived,
      # not stored: RPMS says what the record is but not who entered it or
      # when, so the author and the recorded date are stated unknown. Ids are
      # "<type>-<record id>" (the caller prefixes the patient,
      # FHIR::PatientScopedId); a resource with no id has no Provenance.
      def self.derived_for(patient_dfn, resources)
        resources.filter_map do |resource|
          next if resource[:id].blank?

          type = resource[:resourceType]
          Provenance.new(fhir_id: "#{type.underscore.dasherize}-#{resource[:id]}", target_type: type,
                         target_id: FHIR::PatientScopedId.build(patient_dfn, resource[:id]),
                         agent_type: "author", author_unknown: true)
        end
      end

      def add(provenance)
        @records << provenance
      end

      def clear!
        @records.clear
      end

      def all
        @records.dup
      end

      def for_target(target_type, target_id)
        @records.select { |p| p.target_type == target_type && p.target_id == target_id }
      end

      def by_agent(agent_id)
        @records.select { |p| p.agent_who_id == agent_id }
      end

      def count
        @records.count
      end
    end
  end
end
