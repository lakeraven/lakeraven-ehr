# frozen_string_literal: true

module Lakeraven
  module EHR
    class ObservationsController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead
      include ReleasedLabRead

      # category and code are token parameters: FHIRSearchBundle filters the
      # served resources on them (FHIR::SearchCapabilities), system included.

      # What a released lab result's category is, to test a category search on.
      LAB_CATEGORY = {
        category: [ { coding: [ { system: LabResult::CATEGORY_SYSTEM, code: "laboratory" } ] } ]
      }.freeze

      private

      # Released RPMS lab results (#1025) join the rest; they are not
      # supplemental resources, which the chart and export also read.
      def patient_resources(dfn)
        observations = SupplementalClinicalResources.merged_observations_for_patient(dfn).map(&:to_fhir)
        return observations unless labs_wanted?

        observations + released_lab_specimens(dfn).flat_map do |specimen, ordinal|
          specimen.to_fhir_lab_observations(dfn, ordinal: ordinal)
        end
      end

      # RPMS is not asked for labs a category search or a read could not
      # return. The category test is the one the search filters with.
      def labs_wanted?
        record = action_name == "show" ? params[:id] : (params[:_id] if id_search?)
        return false if record && !FHIR::PatientScopedId::FORMAT.match(record.to_s)&.[](:record).to_s.start_with?("lab-")

        category = FHIR::SearchCapabilities.token_params_for(fhir_resource_type)["category"]
        Array(@fhir_token_searches).all? do |token, wanted|
          !token.equal?(category) || token_matches?(LAB_CATEGORY, token, wanted)
        end
      end
    end
  end
end
