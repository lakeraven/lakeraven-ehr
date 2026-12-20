# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Patient search strict input (#1019, gate round 1): query-string only,
    # no repeated/comma _id name gender, exact _id and DFN identifier.
    # Baseline patients: 1 Anderson F 1980-05-15, 2 MOUSE M 2010-02-14, 3 DOE F 1990-12-25.
    class PatientSearchStrictInputTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PATH = "/lakeraven-ehr/Patient"
      DFN_SYSTEM = "urn:oid:2.16.840.1.113883.4.349"
      FORM = "application/x-www-form-urlencoded"

      setup { setup_smart_auth }
      teardown { teardown_smart_auth }

      def parse
        response.parsed_body.then { |b| b.is_a?(String) ? JSON.parse(b) : b }
      end

      def search(query, headers: @headers)
        get "#{PATH}?#{query}", headers: headers
        parse
      end

      # GET carrying a request body (and optionally a query string).
      def get_with_body(body, content_type: FORM, query: nil, headers: @headers)
        path = query ? "#{PATH}?#{query}" : PATH
        process :get, path, headers: headers.merge("CONTENT_TYPE" => content_type),
                            env: { "RAW_POST_DATA" => body, "rack.input" => StringIO.new(body),
                                   "CONTENT_LENGTH" => body.bytesize.to_s }
        parse
      end

      def assert_outcome_400(body, msg, names: nil)
        assert_response :bad_request, "#{msg}: #{response.body}"
        assert_equal "OperationOutcome", body["resourceType"], msg
        assert_includes body["issue"].first["diagnostics"].to_s, names, msg if names
      end

      def assert_total0(query, headers: @headers)
        body = search(query, headers: headers)
        assert_response :ok, "#{query}: #{response.body}"
        assert_equal 0, body["total"], "#{query}: total"
        assert_empty Array(body["entry"]), query
      end

      def bound_headers(patient)
        token = Doorkeeper::AccessToken.create!(
          application: @oauth_app, resource_owner_id: patient,
          scopes: "patient/Patient.read", expires_in: 3600
        )
        { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
      end

      # -- 1. request body parameters refused -----------------------------------

      [ "family=x", "identifier=3", "name:exact=zzz", "identifier[]=3" ].each do |form|
        test "GET with form body #{form} is refused with 400" do
          body = get_with_body(form)
          assert_outcome_400(body, form)
        end
      end

      test "GET with JSON body identifier array is refused with 400" do
        body = get_with_body('{"identifier":["3"]}', content_type: "application/json")
        assert_outcome_400(body, "json body")
      end

      test "GET with form body alongside a valid query is refused with 400" do
        body = get_with_body("identifier=3", query: "gender=female")
        assert_outcome_400(body, "body plus query")
      end

      # -- 2. repeated _id / name / gender --------------------------------------

      { "_id" => "_id=1&_id=2", "name" => "name=DOE&name=Anderson",
        "gender" => "gender=male&gender=female" }.each do |param, query|
        test "repeated #{param} is refused with 400 naming it" do
          assert_outcome_400(search(query), query, names: param)
        end
      end

      # -- 3. comma in _id / gender ---------------------------------------------

      [ "_id=1,2", "_id=2,1", "gender=male,female" ].each do |query|
        test "#{query} is refused with 400" do
          assert_outcome_400(search(query), query)
        end
      end

      # -- 4. _id is exact -------------------------------------------------------

      [ "01", "1abc", "%201", "1.0" ].each do |value|
        test "_id=#{value} returns total 0" do
          assert_total0("_id=#{value}")
        end
      end

      test "_id=1 still returns patient 1" do
        body = search("_id=1")
        assert_response :ok
        assert_equal 1, body["total"]
        assert_equal "1", body["entry"].first.dig("resource", "id").to_s
      end

      test "_id=01 with identifier=1 returns total 0" do
        assert_total0("_id=01&identifier=1")
      end

      # -- 5. DFN identifier exact compare ---------------------------------------

      [ "#{DFN_SYSTEM}|01", "01", "1.0", "+1" ].each do |value|
        test "identifier #{value} returns total 0" do
          assert_total0("identifier=#{ERB::Util.url_encode(value)}")
        end
      end

      # -- 6. patient-bound token --------------------------------------------------

      test "patient-bound token with _id=1&_id=2 is never 200" do
        body = search("_id=1&_id=2", headers: bound_headers("1"))
        assert_includes [ 400, 403 ], response.status, response.body
        assert_not_includes Array(body["entry"]).map { |e| e.dig("resource", "id").to_s }, "2"
      end

      test "patient-bound token with body _id=2 and query _id=1 is refused with 400" do
        body = get_with_body("_id=2", query: "_id=1", headers: bound_headers("1"))
        assert_outcome_400(body, "bound body _id")
      end
    end
  end
end
