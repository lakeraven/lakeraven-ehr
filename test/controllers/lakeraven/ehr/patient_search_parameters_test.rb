# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Patient search parameters (#1019): identifier in any served system,
    # birthdate with comparison prefixes, and every parameter sent either
    # applied or refused with 400. Baseline patients (test/support/rpms_stand_in/baseline.rb):
    #   1 Anderson,Alice F 1980-05-15 SSN 111-11-1111
    #   2 MOUSE,MICKEY M  M 2010-02-14 SSN 000009999
    #   3 DOE,JANE        F 1990-12-25 SSN 555667777
    class PatientSearchParametersTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      PATH = "/lakeraven-ehr/Patient"
      DFN_SYSTEM = "urn:oid:2.16.840.1.113883.4.349"
      SSN_SYSTEM = "http://hl7.org/fhir/sid/us-ssn"

      SSNS = { "1" => "111-11-1111", "2" => "000009999", "3" => "555667777" }.freeze
      BIRTHDATES = { "1" => Date.new(1980, 5, 15), "2" => Date.new(2010, 2, 14), "3" => Date.new(1990, 12, 25) }.freeze
      GENDERS = { "1" => "female", "2" => "male", "3" => "female" }.freeze
      NAMES = { "1" => "Anderson", "2" => "MOUSE", "3" => "DOE" }.freeze

      setup do
        setup_smart_auth
        # The baseline SSN index holds patient 1 only; give 2 and 3 theirs so a
        # search by any served SSN can find its patient.
        index = {
          "111111111" => 1, "000009999" => 2, "555667777" => 3
        }
        RpmsStandIn.answer(RpmsRpc::Patient, :find_by_ssn) do |ssn|
          dfn = index[ssn.to_s.delete("^0-9")]
          dfn && RpmsStandIn::Baseline::PATIENTS[dfn].merge(dfn: dfn)
        end
      end

      teardown { teardown_smart_auth }

      # -- helpers --------------------------------------------------------------

      def search(query, headers: @headers)
        get "#{PATH}?#{query}", headers: headers
        response.parsed_body.then { |b| b.is_a?(String) ? JSON.parse(b) : b }
      end

      def q(**params)
        params.map { |k, v| "#{k}=#{ERB::Util.url_encode(v)}" }.join("&")
      end

      def ids(body)
        Array(body["entry"]).map { |e| e.dig("resource", "id").to_s }.sort
      end

      def assert_matches(expected, query, headers: @headers)
        body = search(query, headers: headers)
        assert_response :ok, "#{query}: #{response.body}"
        assert_equal "Bundle", body["resourceType"]
        assert_equal expected.sort, ids(body), query
        assert_equal expected.length, body["total"], "#{query}: total"
        body
      end

      def assert_refused_400(query, names: nil)
        body = search(query)
        assert_response :bad_request, "#{query} should be refused: #{response.body}"
        assert_equal "OperationOutcome", body["resourceType"]
        issue = body["issue"].first
        assert_includes %w[invalid not-supported], issue["code"], query
        assert_includes issue["diagnostics"].to_s, names, "diagnostics should name #{names}" if names
        body
      end

      def served_pair?(resource, system, value)
        Array(resource["identifier"]).any? { |i| i["system"] == system && i["value"] == value }
      end

      def bound_headers(patient)
        token = Doorkeeper::AccessToken.create!(
          application: @oauth_app, resource_owner_id: patient,
          scopes: "patient/Patient.read", expires_in: 3600
        )
        { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
      end

      # -- identifier: positive -------------------------------------------------

      %w[1 2 3].each do |dfn|
        test "identifier DFN-system|value returns exactly patient #{dfn}" do
          body = assert_matches([ dfn ], q(identifier: "#{DFN_SYSTEM}|#{dfn}"))
          assert(body["entry"].all? { |e| served_pair?(e["resource"], DFN_SYSTEM, dfn) })
        end

        test "identifier SSN-system|value returns exactly patient #{dfn}" do
          body = assert_matches([ dfn ], q(identifier: "#{SSN_SYSTEM}|#{SSNS[dfn]}"))
          assert(body["entry"].all? { |e| served_pair?(e["resource"], SSN_SYSTEM, SSNS[dfn]) })
        end

        test "bare identifier DFN value matches patient #{dfn}" do
          body = assert_matches([ dfn ], q(identifier: dfn))
          assert(body["entry"].all? { |e| served_pair?(e["resource"], DFN_SYSTEM, dfn) })
        end

        test "bare identifier SSN value matches patient #{dfn}" do
          body = assert_matches([ dfn ], q(identifier: SSNS[dfn]))
          assert(body["entry"].all? { |e| served_pair?(e["resource"], SSN_SYSTEM, SSNS[dfn]) })
        end
      end

      # -- identifier: system is honoured --------------------------------------

      test "DFN system with a patient's SSN as value is an empty bundle" do
        assert_matches([], q(identifier: "#{DFN_SYSTEM}|#{SSNS['1']}"))
      end

      test "SSN system with a DFN as value is an empty bundle" do
        assert_matches([], q(identifier: "#{SSN_SYSTEM}|1"))
      end

      test "identifier with an explicitly empty system is an empty bundle" do
        assert_matches([], q(identifier: "|1"))
        assert_matches([], q(identifier: "|#{SSNS['1']}"))
      end

      # -- identifier: refused --------------------------------------------------

      REFUSED_IDENTIFIERS = {
        "unknown system" => "identifier=#{ERB::Util.url_encode('http://example.org/mrn|1')}",
        "tribal-enrollment-looking system" => "identifier=#{ERB::Util.url_encode('urn:oid:2.16.840.1.113883.999|X')}",
        "system with empty value" => "identifier=#{ERB::Util.url_encode("#{DFN_SYSTEM}|")}",
        "empty value" => "identifier=",
        "more than one pipe" => "identifier=#{ERB::Util.url_encode("#{DFN_SYSTEM}|1|2")}",
        "comma-separated list" => "identifier=#{ERB::Util.url_encode('1,2')}",
        "repeated parameter" => "identifier=1&identifier=2",
        "of-type modifier" => "identifier:of-type=#{ERB::Util.url_encode("#{DFN_SYSTEM}|1")}",
        "text modifier" => "identifier:text=1"
      }.freeze

      REFUSED_IDENTIFIERS.each do |label, query|
        test "identifier #{label} is refused with 400" do
          assert_refused_400(query)
        end
      end

      # -- identifier: AND with other parameters --------------------------------

      test "identifier combined with a name the patient does not have returns total 0" do
        assert_matches([], q(identifier: "#{DFN_SYSTEM}|1", name: "MOUSE"))
        assert_matches([], q(identifier: "#{SSN_SYSTEM}|#{SSNS['1']}", name: "DOE"))
      end

      test "identifier combined with the patient's own name returns the patient" do
        assert_matches(%w[1], q(identifier: "#{DFN_SYSTEM}|1", name: "Anderson"))
      end

      test "identifier combined with a gender the patient does not have returns total 0" do
        assert_matches([], q(identifier: "#{DFN_SYSTEM}|1", gender: "male"))
        assert_matches(%w[2], q(identifier: "#{DFN_SYSTEM}|2", gender: "male"))
      end

      test "identifier combined with a birthdate the patient does not have returns total 0" do
        assert_matches([], q(identifier: "#{DFN_SYSTEM}|1", birthdate: "2010-02-14"))
        assert_matches(%w[1], q(identifier: "#{DFN_SYSTEM}|1", birthdate: "1980-05-15"))
      end

      test "identifier combined with an _id that is another patient returns total 0" do
        assert_matches([], q(identifier: "#{DFN_SYSTEM}|1", _id: "2"))
        assert_matches(%w[1], q(identifier: "#{DFN_SYSTEM}|1", _id: "1"))
      end

      # -- identifier: patient-bound token --------------------------------------

      test "patient-bound token: identifier alone is refused with 403" do
        search(q(identifier: "#{DFN_SYSTEM}|1"), headers: bound_headers("1"))
        assert_response :forbidden
      end

      test "patient-bound token: _id own plus another patient's SSN returns total 0" do
        assert_matches([], q(_id: "1", identifier: "#{SSN_SYSTEM}|#{SSNS['2']}"), headers: bound_headers("1"))
        assert_matches([], q(_id: "1", identifier: SSNS["2"]), headers: bound_headers("1"))
      end

      test "patient-bound token: _id own plus own identifier returns the patient" do
        assert_matches(%w[1], q(_id: "1", identifier: "#{SSN_SYSTEM}|#{SSNS['1']}"), headers: bound_headers("1"))
      end

      # -- birthdate prefixes (expected to pass today) --------------------------

      PIVOT = Date.new(1990, 12, 25)
      PREFIX_RULES = {
        "eq" => ->(d) { d == PIVOT },
        "ne" => ->(d) { d != PIVOT },
        "gt" => ->(d) { d > PIVOT },
        "lt" => ->(d) { d < PIVOT },
        "ge" => ->(d) { d >= PIVOT },
        "le" => ->(d) { d <= PIVOT }
      }.freeze

      # [label, extra params, dfns the other parameters alone would match]
      BIRTHDATE_COMBINATIONS = [
        [ "birthdate alone", {}, %w[1 2 3] ],
        [ "name+birthdate (Anderson)", { name: "Anderson" }, %w[1] ],
        [ "name+birthdate (DOE)", { name: "DOE" }, %w[3] ],
        [ "gender+birthdate (female)", { gender: "female" }, %w[1 3] ],
        [ "gender+birthdate (male)", { gender: "male" }, %w[2] ],
        [ "name+gender+birthdate", { name: "DOE", gender: "female" }, %w[3] ],
        [ "name+gender+birthdate (mismatch)", { name: "DOE", gender: "male" }, [] ]
      ].freeze

      BIRTHDATE_COMBINATIONS.each do |label, extra, base|
        PREFIX_RULES.each do |prefix, rule|
          test "birthdate #{prefix} #{PIVOT.iso8601}: #{label}" do
            expected = base.select { |dfn| rule.call(BIRTHDATES[dfn]) }
            body = assert_matches(expected, q(**extra, birthdate: "#{prefix}#{PIVOT.iso8601}"))
            body["entry"].each do |e|
              assert rule.call(Date.iso8601(e["resource"]["birthDate"])), "served birthDate must satisfy #{prefix}"
            end
          end
        end
      end

      test "birthdate prefix with a date matching no patient exactly" do
        assert_matches([], q(birthdate: "eq1999-01-01"))
        assert_matches(%w[1 2 3], q(birthdate: "ne1999-01-01"))
      end

      [ "1980-13-45", "abc", "ap1980", "ap1980-05-15", "gtabc" ].each do |bad|
        test "birthdate #{bad.inspect} is refused with 400" do
          assert_refused_400(q(birthdate: bad), names: "birthdate")
        end
      end

      # -- every parameter applied or refused -----------------------------------

      [
        %w[family x], %w[address-city x], %w[_summary count], %w[_total accurate], %w[foo bar]
      ].each do |name, value|
        test "undeclared parameter #{name}=#{value} is refused with 400 naming it" do
          assert_refused_400("#{name}=#{value}", names: name)
        end

        test "undeclared parameter #{name} alongside a declared one is refused" do
          assert_refused_400("#{name}=#{value}&gender=female", names: name)
        end
      end

      [
        [ "name:exact", "Anderson" ],
        [ "gender:not", "male" ],
        [ "birthdate:missing", "true" ],
        [ "_id:not", "1" ]
      ].each do |param, value|
        test "modifier #{param} on a declared parameter is refused with 400" do
          assert_refused_400("#{param}=#{value}", names: param.split(":").first)
        end
      end

      test "honoured result and format parameters are not refused" do
        %w[_count=2 _offset=0 _sort=name _elements=id _format=json _count=1&_offset=1].each do |extra|
          get "#{PATH}?gender=female&#{extra}", headers: @headers
          assert_response :ok, "#{extra}: #{response.body}"
        end
      end

      # -- US Core 6.1.0 SHALL combinations -------------------------------------

      SHALL_COMBINATIONS = [
        [ "_id", { _id: "1" }, %w[1] ],
        [ "identifier (DFN system)", { identifier: "#{DFN_SYSTEM}|1" }, %w[1] ],
        [ "identifier (SSN system)", { identifier: "#{SSN_SYSTEM}|#{SSNS['3']}" }, %w[3] ],
        [ "identifier (bare value)", { identifier: "2" }, %w[2] ],
        [ "name", { name: "Anderson" }, %w[1] ],
        [ "birthdate+name", { birthdate: "1990-12-25", name: "DOE" }, %w[3] ],
        [ "birthdate+name with prefix", { birthdate: "ge1990-01-01", name: "DOE" }, %w[3] ],
        [ "gender+name", { gender: "female", name: "Anderson" }, %w[1] ]
      ].freeze

      SHALL_COMBINATIONS.each do |label, params, expected|
        test "US Core SHALL combination #{label} returns the expected patient" do
          assert_matches(expected, q(**params))
        end
      end

      # -- CapabilityStatement --------------------------------------------------

      test "CapabilityStatement declares Patient identifier as token alongside _id name birthdate gender" do
        get "/lakeraven-ehr/metadata"
        assert_response :ok
        resource = JSON.parse(response.body)["rest"].first["resource"].find { |r| r["type"] == "Patient" }
        declared = Array(resource["searchParam"]).to_h { |p| [ p["name"], p["type"] ] }
        assert_equal "token", declared["identifier"], "identifier must be declared as a token"
        %w[_id name birthdate gender].each { |n| assert declared.key?(n), "#{n} must stay declared" }
        assert_equal "date", declared["birthdate"]
        assert_equal "string", declared["name"]
        assert_equal "token", declared["gender"]
      end
    end
  end
end
