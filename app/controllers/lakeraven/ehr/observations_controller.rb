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

      # Days RPMS is read before a date search's lower bound: a served instant
      # and the bound may fall on different days in different zones.
      LAB_FROM_MARGIN = 2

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

      # A date search's lower bound on effectiveDateTime (the collection
      # time): a comma group (OR) bounds at its earliest member, and not at
      # all if one member does not; repeated parameters (AND) at the latest.
      def lab_history_from
        bounds = Array(@fhir_date_searches).flat_map do |_date, groups|
          groups.filter_map do |group|
            lows = group.map(&:lower_bound)
            lows.min unless lows.include?(nil)
          end
        end
        return super if bounds.empty?

        (bounds.max.to_date - LAB_FROM_MARGIN).clamp(HISTORY_FLOOR, SiteTime.today)
      end

      # A search that read labs and left a text-only report, a withheld test or
      # an unreleased specimen out says so, without saying what.
      def fhir_include_entries(page)
        return super unless @labs_omitted

        super + [ {
          resource: {
            resourceType: "OperationOutcome",
            issue: [ { severity: "warning", code: "incomplete",
                       diagnostics: "Some lab reports or results are not shown here." } ]
          },
          search: { mode: "outcome" }
        } ]
      end
    end
  end
end
