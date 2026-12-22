# frozen_string_literal: true

module Lakeraven
  module EHR
    class SpecimensController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead
      include ReleasedLabRead

      private

      def patient_resources(dfn)
        released_lab_specimens(dfn).map { |specimen, ordinal| specimen.to_fhir_specimen(dfn, ordinal: ordinal) }
      end
    end
  end
end
