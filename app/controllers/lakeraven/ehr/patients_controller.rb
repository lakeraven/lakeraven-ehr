# frozen_string_literal: true

module Lakeraven
  module EHR
    class PatientsController < ApplicationController
      disclosure_surface :fhir_api
      include PatientCompartment

      rate_limit only: %i[index show]

      before_action :enforce_patient_context!, only: :show
      before_action :enforce_patient_search_context!, only: :index
      before_action :validate_patient_search_values!, only: :index

      def index
        matches = resolve_patient_search
        # Same as render_bundle / fhir_search_bundle: total is the length of
        # the whole match set, not of this page. _revinclude rows are appended
        # after the page and are not counted.
        total = matches.length
        # A sort reads FHIR elements, so a sorted search orders every match
        # before paging; an unsorted one serializes only the page. Sort keys
        # come from a serialization that does not read race or ethnicity
        # (name, gender, birthDate, and id do not depend on it). The page
        # is serialized afterwards, and that serialization does the read.
        page = if fhir_sort_keys.any?
          fhir_page(patients_in_sort_order(matches)).map(&:to_fhir)
        else
          fhir_page(matches).map(&:to_fhir)
        end

        entries = page.map { |resource| { resource: resource, search: { mode: "match" } } }

        # _revinclude hands the caller resources of ANOTHER type, so it needs
        # that type's read scope like any other read. A `user/Patient.read`
        # token used to receive Provenance entries — including their agent
        # references — because the inclusion was never authorized.
        if params[:_revinclude] == "Provenance:target" && readable_included_types(%w[Provenance]).any?
          page.each do |resource|
            ProvenanceStore.instance.for_target("Patient", "rpms-#{resource[:id]}").each do |prov|
              entries << { resource: prov.to_fhir, search: { mode: "include" } }
            end
          end
        end

        render_fhir_egress(paged_search_bundle(entries, total: total))
      end

      def show
        patient = Patient.find_by_dfn(params[:dfn])

        if patient.nil?
          render_operation_outcome(
            status: :not_found,
            severity: "error",
            code: "not-found",
            diagnostics: "Patient not found"
          )
          return
        end

        render_fhir_egress(patient.to_fhir)
      end

      private

      def enforce_patient_context!
        authorize_patient_context!(params[:dfn])
      end

      # A patient-bound token may search only within its own compartment. An
      # unqualified search (by name, by SSN, or with no parameter at all) is a
      # cross-patient read, so a bound token cannot issue one: it must name
      # its own DFN in `_id`. Unbound (user/ or system/) tokens are unaffected.
      def enforce_patient_search_context!
        authorize_patient_search!(params[:_id])
      end

      # Every parameter given narrows the match set: FHIR search parameters
      # combine with AND. birthdate and gender used to apply only alongside
      # name, and _id discarded every other parameter, so `?birthdate=` alone
      # or `?_id=1&gender=male` returned patients the search had excluded.
      # Each parameter here is declared in FHIR::SearchCapabilities; identifier
      # is not (see there).
      def resolve_patient_search
        results = if params[:_id].present?
          patient = Patient.find_by_dfn(params[:_id])
          patient ? [ patient ] : []
        elsif params[:identifier].present?
          ssn = extract_ssn_from_identifier(params[:identifier])
          ssn ? Patient.search_by_ssn(ssn) : []
        else
          Patient.search(params[:name].to_s)
        end
        results = filter_by_name(results) if params[:name].present? && (params[:_id].present? || params[:identifier].present?)
        if params.key?(:birthdate)
          results = results.select { |patient| date_searches_match?(fhir_without_race_ethnicity(patient)) }
        end
        results = filter_by_gender(results) if params.key?(:gender)
        results
      end

      # The patients the name lookup itself would return, among these.
      def filter_by_name(patients)
        named = Patient.search(params[:name]).map { |p| p.dfn.to_s }
        patients.select { |p| named.include?(p.dfn.to_s) }
      end

      def extract_ssn_from_identifier(identifier)
        # Accept system|value format (e.g. http://hl7.org/fhir/sid/us-ssn|111-11-1111)
        parts = identifier.split("|")
        parts.length == 2 ? parts[1] : identifier
      end

      # Compared as served: PatientSerializer is what turns RPMS sex into a
      # FHIR gender, so a patient matches the gender its own resource shows.
      # Gender and birthDate do not depend on race or ethnicity, so this
      # comparison and the birthdate predicate serialize without reading them.
      def filter_by_gender(patients)
        patients.select { |patient| fhir_without_race_ethnicity(patient)[:gender] == params[:gender] }
      end

      # fhir_sort's stable order, applied to resources that do not read race
      # or ethnicity, mapped back onto these patients.
      def patients_in_sort_order(patients)
        resources = patients.map { |patient| fhir_without_race_ethnicity(patient) }
        by_resource = resources.zip(patients).to_h { |resource, patient| [ resource.object_id, patient ] }
        fhir_sort(resources).map { |resource| by_resource.fetch(resource.object_id) }
      end

      def fhir_without_race_ethnicity(patient)
        patient.to_fhir(race_ethnicity: false)
      end

      GENDERS = %w[male female other unknown].freeze

      # A value this filter cannot apply is refused, not skipped: skipping it
      # answers a search the client did not send. birthdate is a date parameter
      # (FHIRSearchBundle), refused there.
      def validate_patient_search_values!
        return unless params.key?(:gender) && GENDERS.exclude?(params[:gender])

        refuse_search_parameter("gender", "one of #{GENDERS.join(', ')}")
      end
    end
  end
end
