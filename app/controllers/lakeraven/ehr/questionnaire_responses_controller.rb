# frozen_string_literal: true

module Lakeraven
  module EHR
    # Stored PHQ-9 / GAD-7 screenings as US Core QuestionnaireResponse (#1021).
    # PatientScopedRead supplies the scope, compartment and egress seams.
    class QuestionnaireResponsesController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead

      private

      # Only a row that passes its own invariants is served; a row that does
      # not is withheld and logged, never repaired, and never takes the rest
      # of the search down with it. patient_dfn is an integer column; the
      # compartment's DFN is a String, and only a canonical one (the grammar
      # FHIR::PatientScopedId mints ids from) names a stored screening. "01"
      # must not reach patient 1 while the audit and the ids carry "01".
      def patient_resources(dfn)
        return [] unless canonical_dfn?(dfn)

        ScreeningResponse.for_patient(dfn.to_i).filter_map { |screening| served_resource(screening) }
      end

      # A DFN is canonical when it survives a round trip through
      # PatientScopedId unchanged, so this check cannot drift from its FORMAT.
      def canonical_dfn?(dfn)
        FHIR::PatientScopedId.patient_dfn(FHIR::PatientScopedId.build(dfn, "0")) == dfn.to_s
      end

      def served_resource(screening)
        return screening.to_questionnaire_response if screening.publishable?

        Rails.logger.warn("[fhir] screening #{screening.id} withheld: fails its own invariants")
        nil
      rescue StandardError => e
        Rails.logger.warn("[fhir] screening #{screening.id} withheld: #{e.class}")
        nil
      end
    end
  end
end
