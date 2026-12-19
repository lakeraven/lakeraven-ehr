# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class PatientSerializerRaceEthnicityTest < ActiveSupport::TestCase
        CDC = "urn:oid:2.16.840.1.113883.6.238"
        NULL_FLAVOR = "http://terminology.hl7.org/CodeSystem/v3-NullFlavor"
        RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"
        ETH_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity"
        COLLECTION_URL = "https://terminology.lakeraven.com/StructureDefinition/race-ethnicity-collection-method"
        test "multiracial AI/AN and White on file with non-Hispanic ethnicity and observer collection method" do
          on_file = {
            races: [
              row("AMERICAN INDIAN OR ALASKA NATIVE", "1002-5", "OBSERVER", ien: 2),
              row("WHITE", "2106-3", "SELF IDENTIFICATION", ien: 14)
            ],
            ethnicities: [ row("NOT HISPANIC OR LATINO", "2186-5", nil, ien: 2) ]
          }
          result, calls = serialize_on_file(dfn: 42, race: "WHITE", on_file: on_file)
          assert_equal [ 42 ], calls.map(&:to_i)
          race = extension(result, RACE_URL)
          assert_equal %w[1002-5 2106-3].sort, omb_codes(race).sort
          assert_single_text(race)
          assert_includes race_text(race).upcase, "AMERICAN INDIAN OR ALASKA NATIVE"
          assert_includes race_text(race).upcase, "WHITE"
          eth = extension(result, ETH_URL)
          assert_equal [ "2186-5" ], omb_codes(eth)
          assert_single_text(eth)
          refute_equal "Unknown", eth_text(eth)
          assert_includes eth_text(eth).upcase, "NOT HISPANIC OR LATINO"
          assert_race_collection(result, "1002-5", "OBSERVER")
          assert_race_collection(result, "2106-3", "SELF IDENTIFICATION")
        end
        test "race extension distills OMB rows applies detailed and text-only rules ignores legacy scalar" do
          on_file = {
            races: [
              row("AMERICAN INDIAN OR ALASKA NATIVE", "1002-5", nil, ien: 1),
              row("AMERICAN INDIAN OR ALASKA NATIVE", "1002-5", nil, ien: 2),
              row("GUATEMALAN", "1735-0", nil, ien: 3),
              row("OTHER RACE LABEL", "2131-1", "CLERICAL ENTRY", ien: 4),
              row("UNSPECIFIED RACE", nil, nil, ien: 5)
            ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 7, race: "WHITE", on_file: on_file)
          race = extension(result, RACE_URL)
          assert_equal [ "1002-5" ], omb_codes(race)
          assert_equal [ "1735-0" ], detailed_codes(race)
          refute result.to_json.include?("2131-1")
          assert_single_text(race)
          %w[AMERICAN INDIAN OR ALASKA NATIVE GUATEMALAN OTHER RACE LABEL UNSPECIFIED RACE].each do |name|
            assert_includes race_text(race).upcase, name
          end
          refute_includes omb_codes(race), "2106-3"
          other_method = collection_for(result, value_string: "OTHER RACE LABEL")
          refute_nil other_method
          assert_collection_subs(other_method)
          assert_equal "race", sub_ext(other_method, "kind")[:valueCode]
          value = sub_ext(other_method, "value")
          assert_equal "OTHER RACE LABEL", value[:valueString]
          refute value.key?(:valueCoding)
        end
        test "race extension maps UNK and ASKU null flavors to distinct ombCategory codings" do
          { "UNKNOWN" => "UNK", "DECLINED TO ANSWER" => "ASKU" }.each do |name, hl7|
            result, = serialize_on_file(dfn: 13, on_file: { races: [ row(name, hl7, nil, ien: 1) ], ethnicities: [] })
            race = extension(result, RACE_URL)
            assert_equal [ hl7 ], omb_codes(race)
            cat = subs(race).find { |e| e[:url] == "ombCategory" && e.dig(:valueCoding, :code) == hl7 }
            refute_nil cat
            assert_equal NULL_FLAVOR, cat.dig(:valueCoding, :system)
            assert_single_text(race)
            assert_includes race_text(race).upcase, name
          end
        end
        test "ethnicity extension maps OMB and detailed CDC codes without race codes" do
          on_file = {
            races: [],
            ethnicities: [
              row("MEXICAN", "2148-5", nil, ien: 1),
              row("HISPANIC OR LATINO", "2135-2", nil, ien: 2),
              row("MISFILED RACE AS ETHNICITY", "1002-5", nil, ien: 3)
            ]
          }
          result, = serialize_on_file(dfn: 8, on_file: on_file)
          eth = extension(result, ETH_URL)
          assert_equal %w[2135-2], omb_codes(eth)
          assert_equal [ "2148-5" ], detailed_codes(eth)
          refute_includes (omb_codes(eth) + detailed_codes(eth)), "1002-5"
          assert_single_text(eth)
          refute_equal "Unknown", eth_text(eth)
          assert_includes eth_text(eth).upcase, "MEXICAN"
        end
        test "ethnicity collection-method kind value and method sub-extensions match on-file coding" do
          on_file = { races: [], ethnicities: [ row("NOT HISPANIC OR LATINO", "2186-5", "OBSERVER", ien: 2) ] }
          result, = serialize_on_file(dfn: 11, on_file: on_file)
          col = collection_for(result, code: "2186-5")
          refute_nil col
          assert_collection_subs(col)
          assert_equal "ethnicity", sub_ext(col, "kind")[:valueCode]
          assert_equal "OBSERVER", sub_ext(col, "method")[:valueString]
          coding = sub_ext(col, "value")[:valueCoding]
          assert_equal CDC, coding[:system]
          assert_equal "2186-5", coding[:code]
          assert_equal "2186-5", omb_codes(extension(result, ETH_URL)).sole
        end
        test "collection-method extensions skip entries with blank method_name" do
          on_file = {
            races: [ row("WHITE", "2106-3", "", ien: 1), row("ASIAN", "2028-9", "OBSERVER", ien: 2) ],
            ethnicities: [ row("NOT HISPANIC OR LATINO", "2186-5", nil, ien: 1) ]
          }
          result, = serialize_on_file(dfn: 9, on_file: on_file)
          cols = collections(result)
          assert_equal 1, cols.size
          assert_collection_subs(cols.first)
          assert_equal "2028-9", sub_ext(cols.first, "value").dig(:valueCoding, :code)
          assert_equal "OBSERVER", sub_ext(cols.first, "method")[:valueString]
        end
        test "text-only race entry with method_name uses valueString on collection-method value" do
          on_file = { races: [ row("UNSPECIFIED RACE", nil, "OBSERVER", ien: 1) ], ethnicities: [] }
          result, = serialize_on_file(dfn: 12, on_file: on_file)
          col = collection_for(result, value_string: "UNSPECIFIED RACE")
          refute_nil col
          assert_collection_subs(col)
          value = sub_ext(col, "value")
          assert_equal "UNSPECIFIED RACE", value[:valueString]
          refute value.key?(:valueCoding)
        end
        test "read failure uses legacy race only logs without PHI and omits collection-method" do
          patient = build_patient(dfn: 990_551, name: "DOE,JOHN", race: "WHITE")
          calls = []
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            raise RpmsRpc::Client::RpcError, "SECRET-DETAIL-990001"
          end
          result = nil
          log = capture_log { result = PatientSerializer.new(patient).to_h }
          assert_equal [ 990_551 ], calls.map(&:to_i)
          assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL))
          eth = extension(result, ETH_URL)
          assert_empty omb_codes(eth) + detailed_codes(eth)
          assert_empty collections(result)
          assert_match(/race|ethnicity|profile/i, log)
          refute_includes log, "SECRET-DETAIL-990001"
          refute_includes log, "990551"
          refute_includes log, "DOE,JOHN"
        ensure
          restore&.call
        end
        test "empty on-file races fall back to legacy scalar empty ethnicities omit OMB and detailed" do
          result, calls = serialize_on_file(dfn: 10, race: "WHITE", on_file: { races: [], ethnicities: [] })
          assert_equal [ 10 ], calls.map(&:to_i)
          assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL))
          assert_empty omb_codes(extension(result, ETH_URL)) + detailed_codes(extension(result, ETH_URL))
        end
        test "patient without dfn does not call race_ethnicity gateway" do
          calls = []
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            { races: [], ethnicities: [] }
          end
          PatientSerializer.new(build_patient(dfn: nil, race: "WHITE")).to_h
          assert_empty calls
        ensure
          restore&.call
        end
        test "patient to_fhir reflects on-file race and ethnicity read" do
          on_file = {
            races: [ row("AMERICAN INDIAN OR ALASKA NATIVE", "1002-5", "SELF IDENTIFICATION", ien: 2) ],
            ethnicities: [ row("NOT HISPANIC OR LATINO", "2186-5", nil, ien: 2) ]
          }
          patient = build_patient(dfn: 99, race: "WHITE")
          calls = []
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            on_file
          end
          result = patient.to_fhir
          assert_equal [ 99 ], calls.map(&:to_i)
          assert_equal [ "1002-5" ], omb_codes(extension(result, RACE_URL))
          assert_equal [ "2186-5" ], omb_codes(extension(result, ETH_URL))
        ensure
          restore&.call
        end

        private

        def assert_race_collection(result, code, method_name)
          col = collection_for(result, code: code)
          refute_nil col
          assert_collection_subs(col)
          assert_equal "race", sub_ext(col, "kind")[:valueCode]
          assert_equal method_name, sub_ext(col, "method")[:valueString]
          assert_equal code, sub_ext(col, "value").dig(:valueCoding, :code)
        end

        def build_patient(attrs = {})
          Patient.new({ dfn: 1, name: "DOE,JOHN", sex: "M", race: "WHITE" }.merge(attrs))
        end

        def row(name, hl7_value, method_name, ien:)
          { ien: ien, name: name, method: 1, method_name: method_name, hl7_value: hl7_value }
        end

        def serialize_on_file(dfn:, on_file:, race: "WHITE")
          calls = []
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |arg|
            calls << arg
            on_file
          end
          result = PatientSerializer.new(build_patient(dfn: dfn, race: race)).to_h
          [ result, calls ]
        ensure
          restore&.call
        end

        def extension(result, url) = (result[:extension] || []).find { |e| e[:url] == url }
        def subs(ext) = ext[:extension] || []

        def assert_single_text(ext)
          texts = subs(ext).select { |e| e[:url] == "text" }
          assert_equal 1, texts.size
          refute texts.first[:valueString].to_s.empty?
        end

        def assert_collection_subs(col)
          assert_equal %w[kind method value], subs(col).map { |e| e[:url] }.sort
        end

        def omb_codes(ext)
          return [] unless ext

          subs(ext).select { |e| e[:url] == "ombCategory" }.map { |e| e.dig(:valueCoding, :code) }
        end

        def detailed_codes(ext)
          return [] unless ext

          subs(ext).select { |e| e[:url] == "detailed" }.map { |e| e.dig(:valueCoding, :code) }
        end

        def race_text(race) = subs(race).find { |e| e[:url] == "text" }&.dig(:valueString).to_s
        def eth_text(eth) = subs(eth).find { |e| e[:url] == "text" }&.dig(:valueString).to_s

        def collections(result)
          (result[:extension] || []).select { |e| e[:url] == COLLECTION_URL }
        end

        def collection_for(result, code: nil, value_string: nil)
          collections(result).find do |ext|
            val = sub_ext(ext, "value")
            code ? val.dig(:valueCoding, :code) == code : val[:valueString] == value_string
          end
        end

        def sub_ext(ext, url) = subs(ext).find { |e| e[:url] == url } || {}

        def capture_log
          io = StringIO.new
          previous = Rails.logger
          Rails.logger = ActiveSupport::Logger.new(io)
          yield
          io.string
        ensure
          Rails.logger = previous
        end
      end
    end
  end
end
