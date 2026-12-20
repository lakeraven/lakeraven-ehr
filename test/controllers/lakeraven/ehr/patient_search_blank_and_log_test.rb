# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1019 gate round 2: a blank _id or name is refused, never read as absent;
    # a Patient identifier never reaches a log line.
    class PatientSearchBlankAndLogTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PATH = "/lakeraven-ehr/Patient"
      SSN_IDENTIFIER = "http://hl7.org/fhir/sid/us-ssn|000-00-0000"

      setup { setup_smart_auth }
      teardown { teardown_smart_auth }

      def body_of(response)
        response.parsed_body.then { |b| b.is_a?(String) ? JSON.parse(b) : b }
      end

      {
        "_id=" => "_id", "_id" => "_id", "_id=%20" => "_id",
        "name=" => "name", "name" => "name", "name=%20" => "name",
        "_id=1&name=" => "name"
      }.each do |query, param|
        test "a blank #{query.inspect} is refused with 400 naming #{param}" do
          get "#{PATH}?#{query}", headers: @headers

          assert_response :bad_request, "#{query}: #{response.body}"
          body = body_of(response)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_includes body.to_json, param, "the outcome names #{param}"
        end
      end

      test "the engine filters a Patient identifier from logs" do
        filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
        filtered = filter.filter("identifier" => SSN_IDENTIFIER)

        assert_equal "[FILTERED]", filtered["identifier"]
      end

      test "identifier is matched exactly, not as any key containing the word" do
        filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
        filtered = filter.filter("entity_identifier" => "keep-1", "patient_identifier" => "keep-2")

        assert_equal "keep-1", filtered["entity_identifier"]
        assert_equal "keep-2", filtered["patient_identifier"]
      end

      test "a search by identifier leaves no identifier in the filtered path or parameters" do
        get "#{PATH}?identifier=#{SSN_IDENTIFIER}", headers: @headers

        refute_includes request.filtered_path, "000-00-0000"
        refute_includes request.filtered_parameters.to_json, "000-00-0000"
      end
    end
  end
end
