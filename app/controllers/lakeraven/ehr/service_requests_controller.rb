# frozen_string_literal: true

module Lakeraven
  module EHR
    class ServiceRequestsController < ApplicationController
      disclosure_surface :fhir_api
      include PatientScopedRead

      # index and show are limited by PatientScopedRead. This read discloses
      # the same record, so it is limited on its own action: adding it to the
      # shared list would register a route every other including controller
      # does not have.
      rate_limit only: :referral_bundle

      def referral_bundle
        service_request = scoped_service_request
        return render_egress_not_found unless service_request

        patient_resource = referral_patient_resource(service_request)
        return if performed?

        render_fhir_egress(referral_collection(service_request, patient_resource))
      end

      private

      # $referral-bundle discloses the Patient the referral names, so Patient
      # read is required after ServiceRequest read. This runs before the
      # capability check and any RPMS read: a token that cannot read Patient
      # must not learn whether the referral capability is present, and must
      # not reach a gateway.
      def authorize_fhir_scope!
        super
        return if performed?
        return unless action_name == "referral_bundle"
        return if can_read?("Patient")

        render_forbidden("Insufficient scope for reading Patient")
      end

      def scoped_service_request
        scoped_resources(read_patient_dfn).find { |candidate| candidate[:id] == params[:id] }
      end

      # The Patient entry is what PatientsController#show serves for the dfn
      # subject.reference names. A missing patient, or an id that is not that
      # dfn, is not emitted.
      def referral_patient_resource(service_request)
        dfn = subject_patient_dfn(service_request)
        return render_egress_not_found unless dfn == read_patient_dfn

        patient = Patient.find_by_dfn(dfn)
        return render_patient_not_found unless patient

        resource = patient.to_fhir
        return render_egress_not_found unless resource[:id].to_s == dfn

        resource
      end

      def subject_patient_dfn(service_request)
        reference = service_request.dig(:subject, :reference).to_s
        reference.delete_prefix("Patient/") if reference.start_with?("Patient/")
      end

      def render_patient_not_found
        render_operation_outcome(
          status: :not_found,
          severity: "error",
          code: "not-found",
          diagnostics: "Patient not found"
        )
      end

      def referral_collection(service_request, patient_resource)
        {
          resourceType: "Bundle",
          type: "collection",
          timestamp: Time.current.iso8601,
          entry: [ referral_entry(service_request), referral_entry(patient_resource) ]
        }
      end

      def referral_entry(resource)
        { fullUrl: entry_full_url(resource), resource: resource }
      end

      def patient_resources(dfn)
        ServiceRequest.for_patient(dfn).map { |row| ServiceRequest.from_rpms_row(row, patient_dfn: dfn).to_fhir }
      end
    end
  end
end
