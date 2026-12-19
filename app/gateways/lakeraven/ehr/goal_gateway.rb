# frozen_string_literal: true

require "rpms_rpc/api/patient_goal"

module Lakeraven
  module EHR
    # A patient's RPMS goals as Goal records (#1338). RpmsRpc::PatientGoal lists
    # deleted goals too, so those are left out. Only the status codes with an
    # evidenced meaning are mapped (A active, ME met); any other code, or a
    # goal with no name, raises UnreadableGoals rather than guessing. A goal not
    # set (its setting is not "GOAL SET") has no evidenced meaning, so it is not
    # shown as a goal; that raises UnreadableGoals too.
    class GoalGateway
      class UnreadableGoals < StandardError; end

      DELETED = "D"
      GOAL_SET = "GOAL SET"
      LIFECYCLE = {
        "A" => { lifecycle_status: "active" },
        "ME" => { lifecycle_status: "completed", achievement_status: "achieved" }
      }.freeze

      def self.for_patient(dfn, via: default_provider)
        CapabilityGuard.ensure!(:pcc_screens)

        canonical = Patient.canonical_dfn(dfn)
        raise UnreadableGoals, "goals request names no patient" if canonical.nil?

        reply = via.for_patient(canonical)
        raise UnreadableGoals, "goals reply is not a list" unless reply.is_a?(Array) && reply.all?(Hash)

        reply.reject { |row| row[:status] == DELETED }.map { |row| build(canonical, row) }
      end

      def self.build(dfn, row)
        raise UnreadableGoals, "goal is not set" unless row[:setting] == GOAL_SET

        mapping = LIFECYCLE[row[:status]]
        raise UnreadableGoals, "goal status has no mapping" unless mapping
        raise UnreadableGoals, "goal has no name" if row[:name].to_s.strip.empty?

        Goal.new(
          mapping.merge(
            ien: row[:ien].to_s, patient_dfn: dfn.to_s, description: row[:name],
            start_date: row[:start_date], target_date: row[:follow_up_date],
            status_name: row[:status_name], reviews: row[:reviews]
          )
        )
      end
      private_class_method :build

      def self.default_provider
        ::RpmsRpc::PatientGoal
      end
    end
  end
end
