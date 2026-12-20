# frozen_string_literal: true

module Lakeraven
  module EHR
    class SpecimensController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead

      # RPMS answers nothing before a patient's first result: the read stops there.
      HISTORY_FLOOR = Date.new(1900, 1, 1)

      # An RPMS error is never an empty bundle. The message stays in the log.
      rescue_from ::RpmsRpc::Error do |error|
        Rails.logger.error("[rpms] #{controller_path}##{action_name} raised #{error.class}")
        render_operation_outcome(status: :service_unavailable, severity: "error", code: "transient",
                                 diagnostics: "RPMS did not answer.")
      end

      private

      def patient_resources(dfn)
        seen = Hash.new(0)
        LabGateway.released_results(dfn, from: HISTORY_FLOOR, to: Date.today).map do |specimen|
          specimen.to_fhir_specimen(dfn, ordinal: (seen[specimen.record_key] += 1) - 1)
        end
      end
    end
  end
end
