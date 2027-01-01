# frozen_string_literal: true

module Lakeraven
  module EHR
    class GoalsController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead

      private

      def patient_resources(dfn)
        Goal.for_patient(dfn).filter_map { |row| Goal.from_rpms_row(row, patient_dfn: dfn)&.to_fhir }
      end
    end
  end
end
