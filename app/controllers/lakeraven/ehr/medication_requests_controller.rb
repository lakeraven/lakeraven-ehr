# frozen_string_literal: true

module Lakeraven
  module EHR
    class MedicationRequestsController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead

      # status and intent are token parameters: FHIRSearchBundle filters the
      # served resources on them (FHIR::SearchCapabilities), system included.

      private

      def patient_resources(dfn)
        rows = MedicationRequest.for_patient(dfn)
        medications = Medication.for_orders(dfn, rows).index_by(&:order_id)
        rows.map do |row|
          request = MedicationRequest.from_rpms_row(row, patient_dfn: dfn)
          coded = medications[row[:order_id].to_s.strip]
          request.medication_reference = FHIR::PatientScopedId.build(dfn, coded.ien) if coded
          request.to_fhir
        end
      end
    end
  end
end
