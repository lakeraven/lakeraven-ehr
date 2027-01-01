# frozen_string_literal: true

module Lakeraven
  module EHR
    # A patient's RPMS health summary in the chart, by type (#1339). Read
    # only. The page offers the types the site defines; with no type chosen it
    # shows the IHS default (ADULT REGULAR) when the site has it, and
    # otherwise asks the user to pick one. A type the site does not define is
    # refused (422) before any summary is read.
    #
    # Every failure fails closed: a broker error, an error summary, a summary
    # with no sections or of another type reads as "could not be read" (503,
    # or 403 when RPMS refuses the user), never as an empty summary. Those
    # pages show fixed text only; the error's message may carry PHI.
    #
    # Same credential as the chart: a SMART token with DocumentReference read,
    # the token's patient compartment, and the session's deliberate patient
    # context. A backend without the PCC screens says the feature is
    # unavailable (#647).
    class HealthSummariesController < WebController
      include BrowserSmartAuthentication
      include ClinicianPatientContext
      include FeatureUnavailableRendering
      include RpmsUnavailableRendering

      # Handlers match last-registered first; re-register so NotConfiguredError
      # ends the session rather than falling to the generic RpmsRpc::Error 503.
      rescue_from ::RpmsRpc::NotConfiguredError, with: :rpms_identity_missing

      rate_limit only: :show

      DOCUMENT_REFERENCE_RESOURCE = "DocumentReference"

      before_action :authenticate_smart_token!
      before_action :authorize_document_reference_read!
      before_action :load_patient
      before_action :enforce_token_patient_context!
      before_action :enforce_patient_context!

      def show
        @summary_types = HealthSummaryGateway.summary_types
        @summary_type = chosen_summary_type
        return render_unknown_type if @summary_type.nil? && requested_type.present?
        return if @summary_type.nil?

        @summary = HealthSummaryGateway.for_patient(@dfn, summary_type: @summary_type, types: @summary_types)
      rescue *RpmsReadFailure::PASS_THROUGH
        raise
      rescue HealthSummaryGateway::UnknownSummaryType
        render_unknown_type
      rescue ::RpmsRpc::Client::RpcError, HealthSummaryGateway::Unreadable => e
        render_unreadable(e)
      end

      private

      def authorize_document_reference_read!
        return true if can_read?(DOCUMENT_REFERENCE_RESOURCE)

        render_forbidden("Insufficient scope to read #{DOCUMENT_REFERENCE_RESOURCE}")
        false
      end

      def load_patient
        @dfn = params[:dfn]
      end

      def requested_type
        params[:type].to_s.strip
      end

      # The site's spelling of the type asked for, or of the default when no
      # type was asked for and the site has it; nil otherwise.
      def chosen_summary_type
        wanted = requested_type.presence || ::RpmsRpc::HealthSummary::DEFAULT_SUMMARY_TYPE
        @summary_types.find { |name| name.casecmp?(wanted) }
      end

      def render_unknown_type
        @summary = nil
        @unknown_type = true
        render :show, status: :unprocessable_content
      end

      def render_unreadable(error)
        # A closed connection ends the session, as on every RPMS-backed page.
        return end_session_for_closed_rpms! if error.is_a?(::RpmsRpc::Client::RpcError) && rpms_connection_closed?

        # The class only: the message may carry patient data.
        Rails.logger.error("[health_summary] health summary unreadable: #{error.class.name}")
        @summary = nil
        @unreadable = true
        @refused = error.is_a?(::RpmsRpc::Client::RpcRefusedError)
        render :show, status: (@refused ? :forbidden : :service_unavailable)
      end

      def fhir_resource_type = "Patient"

      def direct_audit_identifier
        Patient.canonical_dfn(route_param(:dfn)) || route_param(:dfn) || super
      end
    end
  end
end
