# frozen_string_literal: true

module Lakeraven
  module EHR
    # A patient's goals from RPMS, read only (#1338). When RPMS's goals cannot
    # be read (a refused call, or a goal status with no mapping) the page says
    # so with a 503; it never shows "no goals" for goals it could not read.
    #
    # Same credential as the chart: a SMART token with Goal read, the token's
    # patient compartment, and the session's deliberate patient context.
    class GoalsController < WebController
      include BrowserSmartAuthentication
      include ClinicianPatientContext
      include FeatureUnavailableRendering
      include RpmsUnavailableRendering

      rate_limit only: :index

      GOAL_RESOURCE = "Goal"

      before_action :authenticate_smart_token!
      before_action :authorize_goal_read!
      before_action :load_patient
      before_action :enforce_token_patient_context!
      before_action :enforce_patient_context!

      def index
        @goals = GoalGateway.for_patient(@dfn)
      rescue ::RpmsRpc::Client::RpcError, GoalGateway::UnreadableGoals => e
        # The class only: the message may carry patient data.
        return end_session_for_closed_rpms! if e.is_a?(::RpmsRpc::Client::RpcError) && rpms_connection_closed?

        Rails.logger.error("[goals] goals unreadable: #{e.class.name}")
        @unreadable = true
        @rpms_refusal = e.message if e.is_a?(::RpmsRpc::Client::RpcRefusedError)
        render :index, status: (@rpms_refusal ? :forbidden : :service_unavailable)
      end

      private

      def authorize_goal_read!
        return true if can_read?(GOAL_RESOURCE)

        render_forbidden("Insufficient scope to read #{GOAL_RESOURCE}")
        false
      end

      def load_patient
        @dfn = params[:dfn]
      end

      def fhir_resource_type = "Patient"

      def direct_audit_identifier
        Patient.canonical_dfn(route_param(:dfn)) || route_param(:dfn) || super
      end
    end
  end
end
