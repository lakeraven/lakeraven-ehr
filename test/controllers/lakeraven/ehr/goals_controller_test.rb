# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Goal search and read from BEHOPGAP GETGOAL (#1029), scoped like Procedure.
    class GoalsControllerTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      GOAL = { ien: 5, goal_number: 1, setting: "GOAL SET", status: "A", name: "Walk 30 minutes a day",
               start_date: Date.new(2026, 11, 16), types: [], reviews: [] }.freeze
      DELETED = GOAL.merge(ien: 6, status: "D", name: "Wrong patient goal text")
      NOT_SET = GOAL.merge(ien: 7, setting: "GOAL NOT SET", name: "Unset goal text")

      setup do
        setup_smart_auth
        RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, 1, with: [ GOAL, DELETED, NOT_SET ])
      end
      teardown { teardown_smart_auth }

      test "search returns a searchset Bundle of the patient's served goals only" do
        get "/lakeraven-ehr/Goal", params: { patient: "1" }, headers: @headers
        assert_response :ok
        assert_equal "application/fhir+json", response.media_type
        body = JSON.parse(response.body)
        assert_equal "searchset", body["type"]
        resources = body["entry"].map { |e| e["resource"] }
        assert_equal [ "Goal" ], resources.map { |r| r["resourceType"] }.uniq
        assert_equal [ "Walk 30 minutes a day" ], resources.map { |r| r.dig("description", "text") }
        assert_no_match(/Wrong patient goal text|Unset goal text/, response.body)
      end

      test "search without patient is 400" do
        get "/lakeraven-ehr/Goal", headers: @headers
        assert_response :bad_request
      end

      test "no token is 401" do
        get "/lakeraven-ehr/Goal", params: { patient: "1" }
        assert_response :unauthorized
      end

      test "a read by the id the search returned answers that goal" do
        get "/lakeraven-ehr/Goal", params: { patient: "1" }, headers: @headers
        found = JSON.parse(response.body)["entry"].first["resource"]
        get "/lakeraven-ehr/Goal/#{found['id']}", headers: @headers
        assert_response :ok
        assert_equal "application/fhir+json", response.media_type
        assert_equal found, JSON.parse(response.body)
      end

      test "another patient's id, a deleted goal and an unknown id are 404 with no goal text" do
        %w[3-5 1-6 1-7 1-999].each do |id|
          get "/lakeraven-ehr/Goal/#{id}", headers: @headers
          assert_response :not_found, id
          assert_no_match(/Walk 30|Wrong patient|Unset goal/, response.body, id)
        end
      end

      test "an RPMS read failure is not a searchset Bundle" do
        RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, 1) { |*, **| raise ::RpmsRpc::Client::RpcError, "GETGOAL failed" }
        begin
          get "/lakeraven-ehr/Goal", params: { patient: "1" }, headers: @headers
          assert_not response.successful?, "an unreadable goal list must not look like an empty one"
          assert_no_match(/searchset/, response.body)
        rescue ::RpmsRpc::Client::RpcError
          pass
        end
      end
    end
  end
end
