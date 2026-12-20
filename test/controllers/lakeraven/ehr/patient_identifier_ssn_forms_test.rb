# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # SSN identifier forms against the baseline stand-in as it is (#1019).
    # RpmsRpc::Patient.find_by_ssn answers from the SSN index: a thin row
    # holding patient 1's SSN without punctuation and no date of birth. The
    # full read serves the SSN as RPMS stores it (111-11-1111), so a search
    # must re-read each hit and compare the SSN as 9 digits, dashes ignored.
    class PatientIdentifierSsnFormsTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PATH = "/lakeraven-ehr/Patient"
      SSN_SYSTEM = "http://hl7.org/fhir/sid/us-ssn"

      setup { setup_smart_auth }
      teardown { teardown_smart_auth }

      def search(params)
        query = params.map { |k, v| "#{k}=#{ERB::Util.url_encode(v)}" }.join("&")
        get "#{PATH}?#{query}", headers: @headers
        assert_response :ok, "#{query}: #{response.body}"
        body = response.parsed_body.then { |b| b.is_a?(String) ? JSON.parse(b) : b }
        assert_equal "Bundle", body["resourceType"]
        body
      end

      def ids(body)
        Array(body["entry"]).map { |e| e.dig("resource", "id").to_s }.sort
      end

      test "dashed SSN finds patient 1 with the full patient's birthDate" do
        body = search(identifier: "#{SSN_SYSTEM}|111-11-1111")
        assert_equal %w[1], ids(body)
        assert_equal 1, body["total"]
        assert_equal "1980-05-15", body["entry"].first.dig("resource", "birthDate")
      end

      test "undashed SSN finds patient 1 with the full patient's birthDate" do
        body = search(identifier: "#{SSN_SYSTEM}|111111111")
        assert_equal %w[1], ids(body)
        assert_equal 1, body["total"]
        assert_equal "1980-05-15", body["entry"].first.dig("resource", "birthDate")
      end

      test "SSN with the patient's birthdate finds patient 1" do
        body = search(identifier: "#{SSN_SYSTEM}|111111111", birthdate: "1980-05-15")
        assert_equal %w[1], ids(body)
        assert_equal 1, body["total"]
      end

      test "SSN with another birthdate finds nothing" do
        body = search(identifier: "#{SSN_SYSTEM}|111111111", birthdate: "2010-02-14")
        assert_equal [], ids(body)
        assert_equal 0, body["total"]
      end

      test "an 8-digit SSN finds nothing" do
        body = search(identifier: "#{SSN_SYSTEM}|11111111")
        assert_equal [], ids(body)
        assert_equal 0, body["total"]
      end

      test "an SSN punctuated with dots finds nothing" do
        body = search(identifier: "#{SSN_SYSTEM}|111.11.1111")
        assert_equal [], ids(body)
        assert_equal 0, body["total"]
      end

      test "a bare dashed SSN finds patient 1" do
        body = search(identifier: "111-11-1111")
        assert_equal %w[1], ids(body)
        assert_equal 1, body["total"]
      end
    end
  end
end
