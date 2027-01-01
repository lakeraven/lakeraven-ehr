# frozen_string_literal: true

require "rpms_rpc/api/patient_goal"

module Lakeraven
  module EHR
    class GoalGateway
      def self.for_patient(dfn)
        RpmsRpc::PatientGoal.for_patient(dfn.to_s)
      end
    end
  end
end
