# frozen_string_literal: true

module Lakeraven
  module EHR
    # The read half of PatientScopedRead: GET <type>/<dfn>-<record id> for a
    # type RPMS holds per patient, with no search. The controller says how to
    # read one patient's resources (#patient_resources); the read serves one
    # of exactly those, under FHIR::PatientScopedId.
    #
    # A read binds the patient compartment from the id before anything
    # reaches RPMS, and audits as that patient's record: the accounting of
    # disclosures counts rows against the Patient. An id that names no
    # patient is a 404 for every caller. Only show is routed and throttled.
    module PatientScopedRecordRead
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
        FHIR::PatientScopedId.patient_dfn(params[:id])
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
        return super unless action_name == "show" && read_patient_dfn

        [ "Patient", read_patient_dfn ]
      end
    end
  end
end
