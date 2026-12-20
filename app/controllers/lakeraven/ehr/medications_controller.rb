# frozen_string_literal: true

module Lakeraven
  module EHR
    # Read only: a MedicationRequest references a Medication by id (#1023).
    class MedicationsController < ApplicationController
      disclosure_surface :fhir_api

      def self.unrouted_reads = %i[index]

      include PatientScopedRead

      private

      def patient_resources(dfn)
        Medication.for_patient(dfn).map(&:to_fhir)
      end
    end
  end
end
