# frozen_string_literal: true

module Lakeraven
  module EHR
    # The read of one resource RPMS holds per patient: the half of
    # PatientScopedRead that needs no search route (Medication, #1023, has
    # none). The controller says how to read one patient's resources
    # (#patient_resources); the id is FHIR::PatientScopedId, the compartment
    # is bound from it before anything reaches RPMS, and the read audits as
    # that patient's record. An id that names no patient is a 404.
    module PatientScopedShow
      extend ActiveSupport::Concern
      include PatientCompartment

      included do
        rate_limit only: %i[show]

        before_action :enforce_read_compartment!, only: :show
      end

      def show
        resource = scoped_resources(read_patient_dfn).find { |candidate| candidate[:id] == params[:id] }
        return render_egress_not_found unless resource

        render_fhir_egress(resource)
      end

      private

      def scoped_resources(dfn)
        patient_resources(dfn).map { |resource| resource.merge(id: FHIR::PatientScopedId.build(dfn, resource[:id])) }
      end

      def read_patient_dfn
        FHIR::PatientScopedId.patient_dfn(id_search? ? params[:_id] : params[:id])
      end

      def id_search?
        params[:_id].present? && FHIR::SearchCapabilities.search_params_for(fhir_resource_type).key?("_id")
      end

      def enforce_read_compartment!
        return render_egress_not_found unless read_patient_dfn

        authorize_patient_search!(read_patient_dfn)
      end

      def render_egress_not_found
        render_not_found(fhir_resource_type, params[:id])
      end

      # A withheld capability refuses the same caller a read would (#659).
      def authorize_before_unavailable!
        super
        return if performed? || action_name != "show" || read_patient_dfn.nil?

        authorize_patient_search!(read_patient_dfn)
      end

      def audit_entity_reference
        return super unless (action_name == "show" || id_search?) && read_patient_dfn

        [ "Patient", read_patient_dfn ]
      end
    end
  end
end
