# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1019 gate round 3: Unicode-whitespace _id/name refused, bare declared keys
    # refused, percent-encoded parameter names refused, bound token never 200 on blank _id.
    class PatientSearchUnicodeAndBareKeysTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PATH = "/lakeraven-ehr/Patient"
      SSN_SYSTEM = "http://hl7.org/fhir/sid/us-ssn"

      setup { setup_smart_auth }
      teardown { teardown_smart_auth }

      def body_of(response)
        response.parsed_body.then { |b| b.is_a?(String) ? JSON.parse(b) : b }
      end

      def bound_headers(patient)
        token = Doorkeeper::AccessToken.create!(
          application: @oauth_app, resource_owner_id: patient,
          scopes: "patient/Patient.read", expires_in: 3600
        )
        { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
      end

      def assert_refused(query, param)
        get "#{PATH}?#{query}", headers: @headers

        assert_response :bad_request, "#{query}: #{response.body}"
        body = body_of(response)
        assert_equal "OperationOutcome", body["resourceType"]
        assert_includes body.to_json, param, "#{query}: outcome names #{param}"
      end

      WS = %w[%C2%A0 %E3%80%80 %C2%85 %E2%80%AF %E1%9A%80 %E2%80%83].freeze

      WS.each do |ws|
        {
          "_id=%s" => "_id",
          "name=%s" => "name",
          "_id=%s&gender=female" => "_id",
          "identifier=1&_id=%s" => "_id",
          "_id=1&name=%s" => "name",
          "identifier=1&name=%s" => "name"
        }.each do |tmpl, param|
          query = format(tmpl, ws)
          test "unicode-whitespace #{query} is refused with 400 naming #{param}" do
            assert_refused(query, param)
          end
        end
      end

      {
        "birthdate" => "birthdate",
        "birthdate&gender=female" => "birthdate",
        "_id=1&birthdate" => "birthdate",
        "gender" => "gender",
        "identifier" => "identifier"
      }.each do |query, param|
        test "bare key #{query.inspect} is refused with 400 naming #{param}" do
          assert_refused(query, param)
        end
      end

      [
        "identifie%72=#{SSN_SYSTEM}%7C000-00-0000",
        "gen%64er=female",
        "%69dentifier=#{SSN_SYSTEM}%7C000-00-0000",
        "_i%64=1"
      ].each do |query|
        test "percent-encoded parameter name #{query.inspect} is refused with 400" do
          get "#{PATH}?#{query}", headers: @headers

          assert_response :bad_request, "#{query}: #{response.body}"
        end
      end

      test "percent-encoded identifier VALUE is still accepted" do
        get "#{PATH}?identifier=http%3A%2F%2Fhl7.org%2Ffhir%2Fsid%2Fus-ssn%7C000-00-0000", headers: @headers

        assert_response :ok, response.body
      end

      test "patient-bound token with a no-break-space _id is never 200" do
        get "#{PATH}?_id=%C2%A0", headers: bound_headers("1")

        assert_includes [ 400, 403 ], response.status, response.body
      end
    end
  end
end
