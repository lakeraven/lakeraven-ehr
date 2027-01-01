# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # One BEHOPGAP GETGOAL row (RpmsRpc::PatientGoal.for_patient) as a Goal (#1029).
    class GoalRpmsRowTest < ActiveSupport::TestCase
      ACHIEVEMENT = "http://terminology.hl7.org/CodeSystem/goal-achievement"

      def row(**over)
        { ien: 5, goal_number: 1, setting: "GOAL SET", status: "A", status_name: "ACTIVE",
          start_date: Date.new(2026, 11, 16), follow_up_date: Date.new(2026, 12, 16),
          types: [ "PHYSICAL ACTIVITY" ], name: "Walk 30 minutes a day", reason: "Blood sugar control",
          reviews: [] }.merge(over)
      end

      def fhir(**over) = Goal.from_rpms_row(row(**over), patient_dfn: "1").to_fhir

      test "an active set goal maps to FHIR" do
        goal = fhir
        assert_equal "Goal", goal[:resourceType]
        assert_equal "5", goal[:id]
        assert_equal "active", goal[:lifecycleStatus]
        assert_equal "Walk 30 minutes a day", goal.dig(:description, :text)
        assert_equal "Patient/1", goal.dig(:subject, :reference)
        assert_equal "2026-11-16", goal[:startDate]
        assert_nil goal[:achievementStatus]
      end

      test "the follow-up date is not a target due date" do
        assert_nil fhir[:target]
      end

      test "startDate is absent when the row has none" do
        assert_not fhir(start_date: nil).key?(:startDate)
      end

      test "status codes map to lifecycle and achievement status" do
        { "ME" => [ "completed", "achieved" ], "MA" => [ "active", "sustaining" ],
          "S" => [ "cancelled", nil ] }.each do |code, (lifecycle, achievement)|
          goal = fhir(status: code)
          assert_equal lifecycle, goal[:lifecycleStatus], code
          if achievement
            assert_equal [ { code: achievement, system: ACHIEVEMENT } ], goal.dig(:achievementStatus, :coding), code
          else
            assert_nil goal[:achievementStatus], code
          end
        end
      end

      test "a row that must not be served is nil" do
        [ { status: "D" }, { status: "" }, { status: nil }, { status: "X" },
          { setting: "GOAL NOT SET" }, { setting: nil }, { name: "" }, { name: nil } ].each do |over|
          assert_nil Goal.from_rpms_row(row(**over), patient_dfn: "1"), over.inspect
        end
      end
    end
  end
end
