# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/patient_banner_test_helper"

module Lakeraven
  module EHR
    # A patient's RPMS goals in the chart (#1338). The stand-in answers
    # RpmsRpc::PatientGoal.for_patient with the broker client's own facts,
    # deleted goal included, so GoalGateway's filter runs end to end.
    class GoalsControllerTest < ActionDispatch::IntegrationTest
      include PatientBannerTestHelper

      DFN = "3"
      OTHER_DFN = "2"
      GOALS = "#{MOUNT}/patients/#{DFN}/goals".freeze

      def goal_row(ien:, status:, status_name:, name:, start_date: nil, follow_up_date: nil, reviews: [])
        {
          ien: ien, goal_number: ien, setting: "GOAL SET", status: status, status_name: status_name,
          created_on: Date.new(2026, 1, 5), created_by: "PROVIDER,DEMO", last_modified: Time.new(2026, 1, 5, 9, 0, 0),
          facility: "DEMO CLINIC", provider: "PROVIDER,DEMO", start_date: start_date, follow_up_date: follow_up_date,
          types: [], name: name, reason: nil, reviews: reviews
        }
      end

      def current_and_deleted_goals
        [
          goal_row(ien: 11, status: "A", status_name: "ACTIVE", name: "Walk 20 minutes daily",
                   start_date: Date.new(2026, 6, 1), follow_up_date: Date.new(2026, 12, 1),
                   reviews: [ { date: Date.new(2026, 9, 1), note: "Walking most days" } ]),
          goal_row(ien: 13, status: "D", status_name: "DELETED/ENTERED IN ERROR", name: "Old goal"),
          goal_row(ien: 12, status: "ME", status_name: "MET", name: "Stop tobacco",
                   start_date: Date.new(2025, 3, 1))
        ]
      end

      setup do
        enable_forgery_protection!
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install! do |rpms|
          LakeravenDemoSeeds.seed(rpms)
          rpms.answer(RpmsRpc::PatientGoal, :for_patient, DFN, with: current_and_deleted_goals)
        end
        sign_in_clinician!(scopes: "#{BANNER_SCOPES} user/Goal.read")
        open_patient_context!(DFN)
      end

      teardown do
        restore_forgery_protection!
        teardown_oauth!
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      def page
        Nokogiri::HTML(response.body)
      end

      # ISO or the app's chart date format ("Dec 1, 2026").
      def assert_date_shown(text, date, label)
        assert(text.include?(date.iso8601) || text.include?(date.strftime("%b %-d, %Y")),
               "expected #{label} #{date} in: #{text.squish}")
      end

      def refuse_goal_read!(error)
        RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, DFN) { |*| raise error }
      end

      def assert_goals_unreadable!
        assert_response :service_unavailable
        node = page.at_css("#patient-goals-unreadable")
        assert node, "expected #patient-goals-unreadable"
        assert_match(/could not be read/i, node.text)
        refute_includes response.body, "patient-goals-none"
        refute_match(/no goals/i, response.body)
        assert_nil page.at_css("table#patient-goals")
      end

      test "the goals route is patient_goals, digits only" do
        assert_equal "/patients/#{DFN}/goals", Engine.routes.url_helpers.patient_goals_path(dfn: DFN)
        assert_equal({ controller: "lakeraven/ehr/goals", action: "index", dfn: DFN },
                     Engine.routes.recognize_path("/patients/#{DFN}/goals", method: :get))
        assert_raises(ActionController::RoutingError) do
          Engine.routes.recognize_path("/patients/abc/goals", method: :get)
        end
      end

      test "lists active and met goals with status name, dates and reviews" do
        get GOALS

        assert_response :success
        table = page.at_css("table#patient-goals")
        assert table, "expected table#patient-goals"
        rows = table.css("tbody tr")
        assert_equal 2, rows.size

        walk = rows.find { |r| r.text.include?("Walk 20 minutes daily") }
        assert walk, "expected a row for Walk 20 minutes daily"
        assert_match(/active/i, walk.text)
        assert_date_shown(walk.text, Date.new(2026, 6, 1), "start date")
        assert_date_shown(walk.text, Date.new(2026, 12, 1), "follow-up date")
        assert_date_shown(walk.text, Date.new(2026, 9, 1), "review date")
        assert_includes walk.text, "Walking most days"

        tobacco = rows.find { |r| r.text.include?("Stop tobacco") }
        assert tobacco, "expected a row for Stop tobacco"
        assert_match(/met/i, tobacco.text)
        assert_date_shown(tobacco.text, Date.new(2025, 3, 1), "start date")
      end

      test "a deleted goal is not shown" do
        get GOALS

        assert_response :success
        refute_includes response.body, "Old goal"
      end

      test "a patient with no goals: the page says none are recorded and shows no table" do
        RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, DFN, with: [])

        get GOALS

        assert_response :success
        node = page.at_css("#patient-goals-none")
        assert node, "expected #patient-goals-none"
        assert_match(/no goals/i, node.text)
        assert_nil page.at_css("table#patient-goals")
      end

      test "a refused RPMS goal call: goals could not be read, never 'no goals'" do
        refuse_goal_read!(RpmsRpc::Client::RpcError.new("goal call refused"))

        get GOALS

        assert_goals_unreadable!
      end

      test "a goal status with no mapping: goals could not be read, never 'no goals'" do
        RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, DFN, with: [
          goal_row(ien: 15, status: "S", status_name: "STOPPED", name: "Lose 10 pounds")
        ])

        get GOALS

        assert_goals_unreadable!
      end

      test "a token without Goal read is forbidden and RPMS is not asked" do
        sign_in_clinician!(scopes: BANNER_SCOPES)
        open_patient_context!(DFN)

        get GOALS

        assert_response :forbidden
        assert_empty RpmsStandIn.calls(RpmsRpc::PatientGoal, :for_patient)
      end

      test "a patient-scoped token bound to another patient cannot read this one's goals" do
        other = clinician_token(scopes: "patient/Goal.read", app_name: "smart-patient-app", duz: OTHER_DFN)

        get GOALS, headers: bearer_headers(other)

        assert_response :forbidden
        assert_equal "Forbidden: Patient context mismatch", response.body
        assert_empty RpmsStandIn.calls(RpmsRpc::PatientGoal, :for_patient)
      end
    end
  end
end
