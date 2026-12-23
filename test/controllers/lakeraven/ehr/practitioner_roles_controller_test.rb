# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1031: PractitionerRole from RpmsRpc::Practitioner.roles(duz), one per division.
    class PractitionerRolesControllerTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      BASE = "/lakeraven-ehr/PractitionerRole"
      FORBIDDEN_KEYS = %w[specialty telecom endpoint location active period].freeze

      setup do
        setup_smart_auth
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
          duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: "MEDICINE",
          divisions: [ { ien: 1, name: "Example Health Center" }, { ien: 2, name: "Sample Valley Clinic" },
                       { ien: 3, name: nil } ],
          user_classes: []
        })
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 102, with: nil)
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 103, with: {
          duz: 103, name: "CHEN,JAMES", provider_class: nil, service_section: nil,
          divisions: [ { ien: 1, name: "Example Health Center" } ], user_classes: []
        })
      end

      teardown { teardown_smart_auth }

      test "read serves the role of a division, with an organization and text-only code" do
        get "#{BASE}/101-1", headers: @headers

        assert_response :ok
        assert_equal "application/fhir+json", response.media_type
        body = JSON.parse(response.body)
        assert_equal "PractitionerRole", body["resourceType"]
        assert_equal "101-1", body["id"]
        assert_equal "Practitioner/101", body.dig("practitioner", "reference")
        assert_equal({ "reference" => "Organization/1", "display" => "Example Health Center" }, body["organization"])
        assert_equal [ { "text" => "PHYSICIAN" } ], body["code"]
      end

      test "a served role invents nothing RPMS did not give" do
        get "#{BASE}/101-2", headers: @headers
        body = JSON.parse(response.body)

        FORBIDDEN_KEYS.each { |key| assert_not body.key?(key), "#{key} must be absent" }
        assert_empty empty_paths(body)
        assert_not_includes Array(body.dig("meta", "profile")).join, "us-core-practitionerrole"
      end

      test "a blank provider class has no code key" do
        get "#{BASE}/103-1", headers: @headers

        assert_response :ok
        assert_not JSON.parse(response.body).key?("code")
      end

      test "read is 404 for unknown division, nil roles, nameless division and malformed ids" do
        %w[101-9 102-1 101-3 101 abc 101-1-2 0-1 101-0].each do |id|
          get "#{BASE}/#{id}", headers: @headers
          assert_response :not_found, id
          assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"], id
        end
      end

      test "a malformed id makes no RPMS call" do
        %w[101 abc 101-1-2 0-1 101-0].each { |id| get "#{BASE}/#{id}", headers: @headers }

        assert_empty RpmsStandIn.calls(RpmsRpc::Practitioner, :roles)
      end

      test "search by practitioner returns a role per usable division" do
        [ "101", "Practitioner/101" ].each do |value|
          get BASE, params: { practitioner: value }, headers: @headers

          assert_response :ok, value
          body = JSON.parse(response.body)
          assert_equal "Bundle", body["resourceType"]
          assert_equal "searchset", body["type"]
          assert_equal 2, body["total"]
          assert_equal %w[101-1 101-2], body["entry"].map { |e| e.dig("resource", "id") }
          assert_equal %w[match match], body["entry"].map { |e| e.dig("search", "mode") }
          body["entry"].each do |e|
            assert_equal "PractitionerRole", e["resource"]["resourceType"]
            assert_empty empty_paths(e["resource"])
            FORBIDDEN_KEYS.each { |key| assert_not e["resource"].key?(key) }
          end
        end
      end

      test "search for a practitioner whose roles answer nil is an empty Bundle" do
        get BASE, params: { practitioner: "102" }, headers: @headers

        assert_response :ok
        assert_equal 0, JSON.parse(response.body)["total"]
      end

      test "search refuses a missing, empty or malformed practitioner" do
        [ {}, { practitioner: "" }, { practitioner: "abc" }, { practitioner: "Patient/1" },
          { practitioner: "0" } ].each do |params|
          get BASE, params: params, headers: @headers

          assert_response :bad_request, params.inspect
          assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
        end
      end

      test "search refuses any parameter that is not a result parameter, without calling RPMS" do
        [ { practitioner: "101", specialty: "207Q00000X" }, { practitioner: "101", _id: "101-1" },
          { practitioner: "101", foo: "bar" } ].each do |params|
          get BASE, params: params, headers: @headers

          assert_response :bad_request, params.inspect
          assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
        end
        assert_empty RpmsStandIn.calls(RpmsRpc::Practitioner, :roles)
      end

      test "search honours _count and _offset and allows _format" do
        get BASE, params: { practitioner: "101", _count: "1" }, headers: @headers
        body = JSON.parse(response.body)

        assert_response :ok
        assert_equal 2, body["total"]
        assert_equal 1, body["entry"].length
        assert_includes body["link"].map { |l| l["relation"] }, "next"

        get BASE, params: { practitioner: "101", _count: "1", _offset: "1" }, headers: @headers
        assert_equal %w[101-2], JSON.parse(response.body)["entry"].map { |e| e.dig("resource", "id") }

        get BASE, params: { practitioner: "101", _format: "json" }, headers: @headers
        assert_response :ok
      end

      test "a token without PractitionerRole scope is refused on read and search" do
        teardown_smart_auth
        setup_smart_auth(scopes: "system/Patient.read")

        get "#{BASE}/101-1", headers: @headers
        assert_response :forbidden
        get BASE, params: { practitioner: "101" }, headers: @headers
        assert_response :forbidden
      end

      test "requires auth" do
        get "#{BASE}/101-1"
        assert_response :unauthorized
      end

      test "the CapabilityStatement declares PractitionerRole read and search by practitioner only" do
        get "/lakeraven-ehr/metadata"
        resource = JSON.parse(response.body).dig("rest", 0, "resource").find { |r| r["type"] == "PractitionerRole" }

        assert resource, "PractitionerRole must be declared"
        assert_equal %w[read search-type], resource["interaction"].map { |i| i["code"] }.sort
        assert resource["documentation"].present?
        params = resource["searchParam"].to_a
        assert_equal "reference", params.find { |p| p["name"] == "practitioner" }&.fetch("type")
        assert_not params.any? { |p| p["name"] == "specialty" }
        assert_empty Array(resource["supportedProfile"])
      end

      # --- round 2 amendments (#1031) ---

      test "search honours _elements and marks the entries SUBSETTED" do
        get BASE, params: { practitioner: "101", _elements: "id" }, headers: @headers

        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal "Bundle", body["resourceType"]
        assert_equal 2, body["entry"].length
        body["entry"].each do |entry|
          resource = entry["resource"]
          assert resource.key?("id")
          assert resource.key?("resourceType")
          assert_not resource.key?("organization")
          assert_includes resource.dig("meta", "tag").map { |tag| tag["code"] }, "SUBSETTED"
        end
      end

      test "a repeated practitioner is refused without calling RPMS" do
        get "#{BASE}?practitioner=101&practitioner=102", headers: @headers

        assert_response :bad_request
        assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
        assert_empty RpmsStandIn.calls(RpmsRpc::Practitioner, :roles)
      end

      test "a practitioner longer than 15 digits is refused without calling RPMS" do
        get BASE, params: { practitioner: "9" * 16 }, headers: @headers

        assert_response :bad_request
        assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
        assert_empty RpmsStandIn.calls(RpmsRpc::Practitioner, :roles)
      end

      test "a 15 digit practitioner is well-formed" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, ("9" * 15).to_i, with: nil)

        get BASE, params: { practitioner: "9" * 15 }, headers: @headers

        assert_response :ok
        assert_equal 0, JSON.parse(response.body)["total"]
      end

      test "read of an id with a duz or division over 15 digits is 404 without calling RPMS" do
        [ "#{'9' * 16}-1", "101-#{'9' * 16}" ].each do |id|
          get "#{BASE}/#{id}", headers: @headers

          assert_response :not_found, id
          assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"], id
        end
        assert_empty RpmsStandIn.calls(RpmsRpc::Practitioner, :roles)
      end

      test "a missing practitioner is a required issue and a malformed one is a 400" do
        get BASE, headers: @headers

        assert_response :bad_request
        assert_equal "required", JSON.parse(response.body).dig("issue", 0, "code")

        get BASE, params: { practitioner: "abc" }, headers: @headers
        assert_response :bad_request
      end

      test "system/PractitionerRole.r alone cannot search" do
        teardown_smart_auth
        setup_smart_auth(scopes: "system/PractitionerRole.r")

        get BASE, params: { practitioner: "101" }, headers: @headers

        assert_response :forbidden
      end

      test "system/PractitionerRole.s alone cannot read by id" do
        teardown_smart_auth
        setup_smart_auth(scopes: "system/PractitionerRole.s")

        get "#{BASE}/101-1", headers: @headers

        assert_response :forbidden
      end

      # --- round 3 amendments (#1031) ---

      test "a bracketed practitioner parameter is malformed, not missing" do
        [ "?practitioner[]=101", "?practitioner[a]=101" ].each do |query|
          get "#{BASE}#{query}", headers: @headers

          assert_response :bad_request, query
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"], query
          assert_not_equal "required", body.dig("issue", 0, "code"), query
        end
        assert_empty RpmsStandIn.calls(RpmsRpc::Practitioner, :roles)
      end

      private

      def empty_paths(node, path = "")
        case node
        when Hash
          node.flat_map { |k, v| empty?(v) ? [ "#{path}/#{k}" ] : empty_paths(v, "#{path}/#{k}") }
        when Array
          node.each_with_index.flat_map { |v, i| empty?(v) ? [ "#{path}/#{i}" ] : empty_paths(v, "#{path}/#{i}") }
        else []
        end
      end

      def empty?(value) = value.nil? || value == "" || value == [] || value == {}
    end
  end
end
