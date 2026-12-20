# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1019: empty query segments (?&name=DOE, ?name=DOE&&gender=female, ?name=DOE&)
    # are dropped before the parameter checks, so a request with them is answered
    # exactly as the same request without them and never raises.
    class PatientSearchEmptySegmentsTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PATH = "/lakeraven-ehr/Patient"

      setup { setup_smart_auth }
      teardown { teardown_smart_auth }

      def body_of(response)
        response.parsed_body.then { |b| b.is_a?(String) ? JSON.parse(b) : b }
      end

      def fetch(query)
        get(query.empty? ? PATH : "#{PATH}?#{query}", headers: @headers)
        [ response.status, body_of(response) ]
      end

      def entry_ids(body)
        Array(body["entry"]).map { |e| e.dig("resource", "id") }
      end

      # The query with empty segments is answered like the one without them.
      def assert_same_as(with_empty, without_empty)
        expected_status, expected_body = fetch(without_empty)
        status, body = fetch(with_empty)

        assert_equal expected_status, status, "#{with_empty.inspect} vs #{without_empty.inspect}: #{response.body}"
        return unless expected_status == 200

        assert_equal "Bundle", body["resourceType"]
        assert_equal expected_body["total"], body["total"]
        assert_equal entry_ids(expected_body), entry_ids(body)
      end

      {
        "&name=DOE" => "name=DOE",
        "name=DOE&&gender=female" => "name=DOE&gender=female",
        "name=DOE&" => "name=DOE",
        "&&name=DOE&&" => "name=DOE",
        "&" => "",
        "&&" => ""
      }.each do |with_empty, without_empty|
        test "#{with_empty.inspect} is answered like #{without_empty.inspect}" do
          assert_same_as(with_empty, without_empty)

          assert_equal 200, response.status, response.body
        end
      end

      test "?&name=DOE is a 200 searchset Bundle" do
        status, body = fetch("&name=DOE")

        assert_equal 200, status, response.body
        assert_equal "Bundle", body["resourceType"]
        assert_equal "searchset", body["type"]
      end

      {
        "&gender=bogus" => "gender=bogus",
        "gender=bogus&" => "gender=bogus",
        "&name=" => "name=",
        "name=&&gender=female" => "name=&gender=female",
        "&&birthdate" => "birthdate",
        "&birthdate&" => "birthdate",
        "&gen%64er=female" => "gen%64er=female",
        "&&gen%64er=female&" => "gen%64er=female"
      }.each do |with_empty, without_empty|
        test "#{with_empty.inspect} is refused like #{without_empty.inspect}" do
          assert_same_as(with_empty, without_empty)

          assert_response :bad_request, response.body
        end
      end
    end
  end
end
