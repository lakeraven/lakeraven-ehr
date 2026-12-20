# frozen_string_literal: true

module Lakeraven
  module EHR
    # Provenance read (#1017): derived for each Procedure the Procedure read
    # serves, under "<dfn>-procedure-<ien>". A Provenance discloses which
    # records exist, so reading one also needs read scope on its target type.
    class ProvenancesController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRecordRead

      TARGET_PREFIX = "procedure-"

      # The Provenance scope and the compartment are checked before this
      # (before actions); an id naming no Procedure is a 404 without a read.
      def show
        return render_egress_not_found unless procedure_id?
        return render_forbidden("Insufficient scope for reading Procedure") unless can_read?("Procedure")

        super
      end

      private

      def procedure_id?
        params[:id].to_s.delete_prefix("#{read_patient_dfn}-").start_with?(TARGET_PREFIX)
      end

      def patient_resources(dfn)
        procedures = Procedure.for_patient(dfn).map { |row| Procedure.from_rpms_row(row, patient_dfn: dfn).to_fhir }
        ProvenanceStore.derived_for(dfn, procedures).map(&:to_fhir)
      end
    end
  end
end
