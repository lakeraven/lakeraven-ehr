# frozen_string_literal: true

require "test_helper"

# A patient's RPMS goals as Goal records (#1338). Read only, over
# RpmsRpc::PatientGoal.for_patient, whose reply lists deleted goals too: the
# gateway leaves them out and fails closed on a status it has no mapping for.
module Lakeraven
  module EHR
    class GoalGatewayTest < ActiveSupport::TestCase
      include IhsFeatureAvailabilityTestHelper

      DFN = "3"

      class FakePatientGoal
        attr_reader :calls

        def initialize(rows = [], raises: nil)
          @rows = rows
          @raises = raises
          @calls = []
        end

        def for_patient(dfn)
          @calls << dfn
          raise @raises if @raises

          @rows
        end
      end

      def goal_row(ien:, status:, status_name:, name:, start_date: nil, follow_up_date: nil, reviews: [])
        {
          ien: ien, goal_number: ien, setting: "GOAL SET", status: status, status_name: status_name,
          created_on: Date.new(2026, 1, 5), created_by: "PROVIDER,DEMO", last_modified: Time.new(2026, 1, 5, 9, 0, 0),
          facility: "DEMO CLINIC", provider: "PROVIDER,DEMO", start_date: start_date, follow_up_date: follow_up_date,
          types: [ "PHYSICAL ACTIVITY" ], name: name, reason: nil, reviews: reviews
        }
      end

      def walk_row
        goal_row(ien: 11, status: "A", status_name: "ACTIVE", name: "Walk 20 minutes daily",
                 start_date: Date.new(2026, 6, 1), follow_up_date: Date.new(2026, 12, 1),
                 reviews: [ { date: Date.new(2026, 9, 1), note: "Walking most days" } ])
      end

      def tobacco_row
        goal_row(ien: 12, status: "ME", status_name: "MET", name: "Stop tobacco",
                 start_date: Date.new(2025, 3, 1), follow_up_date: nil)
      end

      def deleted_row
        goal_row(ien: 13, status: "D", status_name: "DELETED/ENTERED IN ERROR", name: "Old goal")
      end

      test "returns one Goal per current goal in RPMS order, leaving deleted goals out" do
        fake = FakePatientGoal.new([ walk_row, deleted_row, tobacco_row ])

        goals = GoalGateway.for_patient(DFN, via: fake)

        assert_equal [ DFN ], fake.calls.map(&:to_s)
        assert(goals.all? { |g| g.is_a?(Goal) })
        assert_equal [ "Walk 20 minutes daily", "Stop tobacco" ], goals.map(&:description)
        refute_includes goals.map(&:description), "Old goal"
      end

      test "maps an active goal's fields, reviews and RPMS status name" do
        goal = GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ walk_row ])).first

        assert_equal "11", goal.ien
        assert_equal DFN, goal.patient_dfn
        assert_equal "Walk 20 minutes daily", goal.description
        assert_equal "active", goal.lifecycle_status
        assert_nil goal.achievement_status
        assert_equal Date.new(2026, 6, 1), goal.start_date
        assert_equal Date.new(2026, 12, 1), goal.target_date
        assert_equal "ACTIVE", goal.status_name
        assert_equal [ { date: Date.new(2026, 9, 1), note: "Walking most days" } ], goal.reviews
      end

      test "maps a met goal to completed and achieved, absent dates staying nil" do
        goal = GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ tobacco_row ])).first

        assert_equal "completed", goal.lifecycle_status
        assert_equal "achieved", goal.achievement_status
        assert_equal "MET", goal.status_name
        assert_nil goal.target_date
        assert_equal [], goal.reviews
      end

      test "a goal with no start or follow-up date gets no fabricated date" do
        row = goal_row(ien: 14, status: "A", status_name: "ACTIVE", name: "Drink more water")

        goal = GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ row ])).first

        assert_nil goal.start_date
        assert_nil goal.target_date
      end

      [ "MA", "S", nil, "" ].each do |code|
        test "status #{code.inspect} has no evidenced mapping, so the gateway raises UnreadableGoals" do
          row = goal_row(ien: 15, status: code, status_name: "SOMETHING", name: "Lose 10 pounds")

          assert_raises(GoalGateway::UnreadableGoals) do
            GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ walk_row, row ]))
          end
        end
      end

      test "a goal with a blank name raises UnreadableGoals" do
        row = goal_row(ien: 16, status: "A", status_name: "ACTIVE", name: " ")

        assert_raises(GoalGateway::UnreadableGoals) do
          GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ row ]))
        end
      end

      test "an empty reply returns no goals" do
        assert_equal [], GoalGateway.for_patient(DFN, via: FakePatientGoal.new([]))
      end

      test "an RpcError from the broker client propagates instead of reading as no goals" do
        fake = FakePatientGoal.new(raises: RpmsRpc::Client::RpcError.new("refused"))

        assert_raises(RpmsRpc::Client::RpcError) { GoalGateway.for_patient(DFN, via: fake) }
      end

      test "reads RpmsRpc::PatientGoal by default" do
        RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, DFN, with: [ walk_row ])

        goals = GoalGateway.for_patient(DFN)

        assert_equal [ "Walk 20 minutes daily" ], goals.map(&:description)
        assert_equal 1, RpmsStandIn.calls(RpmsRpc::PatientGoal, :for_patient).size
      end

      test "a backend without pcc_screens raises FeatureUnavailable without calling RPMS" do
        fake = FakePatientGoal.new([ walk_row ])

        with_restricted_backend do
          assert_feature_unavailable(:pcc_screens) { GoalGateway.for_patient(DFN, via: fake) }
        end
        assert_empty fake.calls
      end

      # Round 2 (#1338 gate review): RpmsRpc::PatientGoal answers [] without
      # calling RPMS for a dfn that is not canonical (/\A[1-9]\d*\z/), while
      # the route and the session context treat "03" as patient 3. The gateway
      # asks for the canonical dfn, and refuses one that names no patient.
      test "a non-canonical dfn with leading zeros asks the provider for the canonical dfn" do
        fake = FakePatientGoal.new([ walk_row ])

        goals = GoalGateway.for_patient("03", via: fake)

        assert_equal [ "3" ], fake.calls.map(&:to_s)
        assert_equal [ "3" ], goals.map(&:patient_dfn)
        assert_equal({ reference: "Patient/3" }, goals.first.to_fhir[:subject])
      end

      [ "0", "abc" ].each do |dfn|
        test "dfn #{dfn.inspect} names no patient: UnreadableGoals, and the provider is never asked" do
          fake = FakePatientGoal.new([ walk_row ])

          assert_raises(GoalGateway::UnreadableGoals) { GoalGateway.for_patient(dfn, via: fake) }
          assert_empty fake.calls
        end
      end

      [ nil, { status: "A" }, "1^WALK" ].each do |reply|
        test "a non-Array provider reply (#{reply.class}) raises UnreadableGoals, never reads as no goals" do
          assert_raises(GoalGateway::UnreadableGoals) do
            GoalGateway.for_patient(DFN, via: FakePatientGoal.new(reply))
          end
        end
      end

      # Round 3 (#1338 gate review): RpmsRpc::PatientGoal rows carry setting
      # "GOAL SET" or "GOAL NOT SET". Nothing evidences what a NOT SET row's
      # other fields mean, so any non-deleted row whose setting is not exactly
      # "GOAL SET" is unreadable rather than shown or guessed at.
      test "an active, named GOAL NOT SET row raises UnreadableGoals, never reads as a goal" do
        row = goal_row(ien: 17, status: "A", status_name: "ACTIVE", name: "Reduce A1C").merge(setting: "GOAL NOT SET")

        assert_raises(GoalGateway::UnreadableGoals) do
          GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ walk_row, row ]))
        end
      end

      test "a row with no setting raises UnreadableGoals" do
        row = goal_row(ien: 18, status: "A", status_name: "ACTIVE", name: "Reduce A1C").merge(setting: nil)

        assert_raises(GoalGateway::UnreadableGoals) do
          GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ walk_row, row ]))
        end
      end

      test "a deleted GOAL NOT SET row is simply left out" do
        row = deleted_row.merge(setting: "GOAL NOT SET")

        goals = GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ walk_row, row ]))

        assert_equal [ "Walk 20 minutes daily" ], goals.map(&:description)
      end

      test "each goal serializes as a FHIR Goal with lifecycleStatus, subject and target due date" do
        walk, tobacco = GoalGateway.for_patient(DFN, via: FakePatientGoal.new([ walk_row, tobacco_row ]))

        fhir = walk.to_fhir
        assert_equal "Goal", fhir[:resourceType]
        assert_equal "active", fhir[:lifecycleStatus]
        assert_equal({ reference: "Patient/#{DFN}" }, fhir[:subject])
        assert_equal "2026-12-01", fhir[:target].first[:dueDate]

        met = tobacco.to_fhir
        assert_equal "completed", met[:lifecycleStatus]
        assert_equal "achieved", met[:achievementStatus][:coding].first[:code]
        assert_equal({ reference: "Patient/#{DFN}" }, met[:subject])
      end
    end
  end
end
