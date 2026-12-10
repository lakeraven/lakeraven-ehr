# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class PatientRaceEthnicityRulesTest < ActiveSupport::TestCase
        CDC = "urn:oid:2.16.840.1.113883.6.238"
        NULL_FLAVOR = "http://terminology.hl7.org/CodeSystem/v3-NullFlavor"
        RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"
        ETH_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity"
        COLLECTION_URL = "https://terminology.lakeraven.com/StructureDefinition/race-ethnicity-collection-method"

        OMB_RACES = %w[1002-5 2028-9 2054-5 2076-8 2106-3].freeze

        # -- Rule 1: ethnicity ombCategory 0..1; conflict drops all omb ----------

        test "ethnicity omits all ombCategory when two distinct OMB ethnicity codes are on file" do
          on_file = {
            races: [],
            ethnicities: [
              row("HISPANIC OR LATINO", "2135-2", "SELF IDENTIFICATION", ien: 1),
              row("NOT HISPANIC OR LATINO", "2186-5", "OBSERVER", ien: 2)
            ]
          }
          result, = serialize_on_file(dfn: 501, on_file: on_file)
          eth = extension(result, ETH_URL)
          assert_empty omb_codes(eth)
          assert_includes eth_text(eth).upcase, "HISPANIC OR LATINO"
          assert_includes eth_text(eth).upcase, "NOT HISPANIC OR LATINO"

          col_hispanic = collection_for(result, value_string: "HISPANIC OR LATINO")
          refute_nil col_hispanic
          value_h = sub_ext(col_hispanic, "value")
          assert_equal "HISPANIC OR LATINO", value_h[:valueString]
          refute value_h.key?(:valueCoding)

          col_nh = collection_for(result, value_string: "NOT HISPANIC OR LATINO")
          refute_nil col_nh
          value_n = sub_ext(col_nh, "value")
          assert_equal "NOT HISPANIC OR LATINO", value_n[:valueString]
          refute value_n.key?(:valueCoding)
        end

        test "ethnicity omits ombCategory when UNK is on file beside a real OMB ethnicity code" do
          on_file = {
            races: [],
            ethnicities: [
              row("NOT HISPANIC OR LATINO", "2186-5", nil, ien: 1),
              row("UNKNOWN", "UNK", "OBSERVER", ien: 2)
            ]
          }
          result, = serialize_on_file(dfn: 502, on_file: on_file)
          eth = extension(result, ETH_URL)
          assert_empty omb_codes(eth)
          assert_includes eth_text(eth).upcase, "NOT HISPANIC OR LATINO"
          assert_includes eth_text(eth).upcase, "UNKNOWN"

          col_unk = collection_for(result, value_string: "UNKNOWN")
          refute_nil col_unk
          assert_equal "UNKNOWN", sub_ext(col_unk, "value")[:valueString]
          refute sub_ext(col_unk, "value").key?(:valueCoding)
        end

        test "ethnicity detailed codes are still sent when ombCategory conflicts" do
          on_file = {
            races: [],
            ethnicities: [
              row("MEXICAN", "2148-5", nil, ien: 1),
              row("HISPANIC OR LATINO", "2135-2", nil, ien: 2),
              row("NOT HISPANIC OR LATINO", "2186-5", nil, ien: 3)
            ]
          }
          result, = serialize_on_file(dfn: 503, on_file: on_file)
          eth = extension(result, ETH_URL)
          assert_empty omb_codes(eth)
          assert_equal [ "2148-5" ], detailed_codes(eth)
        end

        # -- Rule 2: null flavors beside real codes; dual null conflict ----------

        test "race UNK beside OMB code is text only and ombCategory is the real code only" do
          on_file = {
            races: [
              row("AMERICAN INDIAN OR ALASKA NATIVE", "1002-5", nil, ien: 1),
              row("UNKNOWN", "UNK", "OBSERVER", ien: 2)
            ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 601, on_file: on_file)
          race = extension(result, RACE_URL)
          assert_equal [ "1002-5" ], omb_codes(race)
          refute_includes omb_codes(race), "UNK"
          assert_includes race_text(race).upcase, "UNKNOWN"

          col = collection_for(result, value_string: "UNKNOWN")
          refute_nil col
          assert_equal "UNKNOWN", sub_ext(col, "value")[:valueString]
          refute sub_ext(col, "value").key?(:valueCoding)
        end

        test "race UNK and ASKU together omit both from ombCategory and appear in text only" do
          on_file = {
            races: [
              row("UNKNOWN", "UNK", nil, ien: 1),
              row("DECLINED TO ANSWER", "ASKU", nil, ien: 2)
            ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 602, on_file: on_file)
          race = extension(result, RACE_URL)
          assert_empty omb_codes(race)
          assert_includes race_text(race).upcase, "UNKNOWN"
          assert_includes race_text(race).upcase, "DECLINED"
        end

        test "all five OMB race codes with UNK and ASKU yield exactly five ombCategory codings" do
          races = OMB_RACES.map.with_index do |code, i|
            row("RACE ROW #{i}", code, nil, ien: i + 1)
          end + [
            row("UNKNOWN", "UNK", nil, ien: 10),
            row("DECLINED TO ANSWER", "ASKU", nil, ien: 11)
          ]
          result, = serialize_on_file(dfn: 603, on_file: { races: races, ethnicities: [] })
          race = extension(result, RACE_URL)
          assert_equal OMB_RACES.sort, omb_codes(race).sort
          assert_equal 5, omb_codes(race).size
        end

        # -- Rule 3: blank or nil name; ignored rows; collection values ----------

        test "race row with blank name and OMB code uses code display in text" do
          on_file = {
            races: [ row("", "1002-5", nil, ien: 1) ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 701, on_file: on_file)
          race = extension(result, RACE_URL)
          assert_includes race_text(race), "American Indian or Alaska Native"
          refute race_text(race).strip.empty?
        end

        test "race row with blank name and detailed code without display uses the code in text" do
          on_file = {
            races: [ row(nil, "1735-0", nil, ien: 1) ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 702, on_file: on_file)
          race = extension(result, RACE_URL)
          assert_includes race_text(race), "1735-0"
        end

        test "race row with neither name nor code is ignored for text and collection" do
          on_file = {
            races: [
              row(nil, nil, "OBSERVER", ien: 1),
              row("WHITE", "2106-3", nil, ien: 2)
            ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 703, on_file: on_file)
          refute collection_for(result, value_string: "")
          refute collection_for(result, code: nil)
          cols = collections(result)
          cols.each do |col|
            val = sub_ext(col, "value")
            refute val[:valueString].to_s.empty? if val.key?(:valueString)
          end
        end

        test "only ignored race row uses legacy Patient race scalar" do
          on_file = { races: [ row(nil, nil, "OBSERVER", ien: 1) ], ethnicities: [] }
          result, = serialize_on_file(dfn: 704, race: "WHITE", on_file: on_file)
          race = extension(result, RACE_URL)
          assert_equal [ "2106-3" ], omb_codes(race)
          assert_empty collections(result)
        end

        test "text-only race row with blank name and method_name emits no collection-method" do
          on_file = { races: [ row(nil, nil, "OBSERVER", ien: 1) ], ethnicities: [] }
          result, = serialize_on_file(dfn: 705, race: "WHITE", on_file: on_file)
          assert_empty collections(result)
        end

        # -- Rule 4: CDC mod-10 check digit --------------------------------------

        test "invalid CDC check digit 1003-9 is text only never detailed" do
          on_file = {
            races: [ row("INVALID CHECK RACE", "1003-9", nil, ien: 1) ],
            ethnicities: []
          }
          result, = serialize_on_file(dfn: 801, on_file: on_file)
          race = extension(result, RACE_URL)
          assert_empty omb_codes(race) + detailed_codes(race)
          assert_includes race_text(race).upcase, "INVALID CHECK RACE"
        end

        test "invalid CDC check digit 2149-0 ethnicity is text only never detailed" do
          on_file = {
            races: [],
            ethnicities: [ row("INVALID CHECK ETH", "2149-0", nil, ien: 1) ]
          }
          result, = serialize_on_file(dfn: 802, on_file: on_file)
          eth = extension(result, ETH_URL)
          assert_empty omb_codes(eth) + detailed_codes(eth)
          assert_includes eth_text(eth).upcase, "INVALID CHECK ETH"
        end

        test "valid CDC check digits 1735-0 and 2148-5 are detailed codings" do
          on_file = {
            races: [ row("GUATEMALAN", "1735-0", nil, ien: 1) ],
            ethnicities: [ row("MEXICAN", "2148-5", nil, ien: 2) ]
          }
          result, = serialize_on_file(dfn: 803, on_file: on_file)
          assert_equal [ "1735-0" ], detailed_codes(extension(result, RACE_URL))
          assert_equal [ "2148-5" ], detailed_codes(extension(result, ETH_URL))
        end

        # -- Rule 5: DFN guard ---------------------------------------------------

        test "dfn zero and string zero do not call gateway and use legacy race" do
          calls = []
          gateway_reply = { races: [ row("ASIAN", "2028-9", nil, ien: 1) ], ethnicities: [] }
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            gateway_reply
          end
          [ { dfn: 0, race: "WHITE" }, { dfn: "0", race: "WHITE" } ].each do |attrs|
            calls.clear
            result = PatientSerializer.new(build_patient(attrs)).to_h
            assert_empty calls, "gateway must not be called for dfn #{attrs[:dfn].inspect}"
            assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL))
          end
        ensure
          restore&.call
        end

        test "positive digit-string dfn calls gateway" do
          calls = []
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            { races: [], ethnicities: [] }
          end
          PatientSerializer.new(build_patient(dfn: "77")).to_h
          assert_equal [ 77 ], calls.map(&:to_i)
        ensure
          restore&.call
        end

        test "Patient from_fhir without dfn serializes without raising" do
          patient = Patient.from_fhir(
            { "resourceType" => "Patient", "name" => [ { "family" => "TEST" } ] }
          )
          assert_nothing_raised { patient.to_fhir }
        end

        # -- Rule 6: empty ethnicity text "Not recorded" -----------------------

        test "successful read with no ethnicity rows uses Not recorded not Unknown" do
          result, = serialize_on_file(dfn: 901, on_file: { races: [ row("WHITE", "2106-3", nil, ien: 1) ], ethnicities: [] })
          eth = extension(result, ETH_URL)
          assert_empty omb_codes(eth) + detailed_codes(eth)
          assert_equal "Not recorded", eth_text(eth)
        end

        test "successful read with only ignored ethnicity rows uses Not recorded" do
          on_file = {
            races: [],
            ethnicities: [ row(nil, nil, nil, ien: 1) ]
          }
          result, = serialize_on_file(dfn: 902, on_file: on_file)
          eth = extension(result, ETH_URL)
          assert_equal "Not recorded", eth_text(eth)
        end

        # -- Rule 7: memoization per Patient instance ----------------------------

        test "to_fhir twice on one Patient calls race_ethnicity once" do
          patient = build_patient(dfn: 1001)
          calls = []
          gateway_reply = { races: [ row("WHITE", "2106-3", nil, ien: 1) ], ethnicities: [] }
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            gateway_reply
          end
          patient.to_fhir
          patient.to_fhir
          assert_equal 1, calls.size
        ensure
          restore&.call
        end

        test "failed race ethnicity read is not retried on second to_fhir for same patient" do
          patient = build_patient(dfn: 1002, race: "WHITE")
          attempts = 0
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |_dfn|
            attempts += 1
            raise RpmsRpc::Client::RpcError, "fail once"
          end
          patient.to_fhir
          patient.to_fhir
          assert_equal 1, attempts
        ensure
          restore&.call
        end

        test "two Patient instances each trigger one race ethnicity read" do
          calls = []
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
            calls << dfn
            { races: [], ethnicities: [] }
          end
          PatientSerializer.new(build_patient(dfn: 1003)).to_h
          PatientSerializer.new(build_patient(dfn: 1004)).to_h
          assert_equal 2, calls.size
        ensure
          restore&.call
        end

        # -- Rule 8: malformed replies, no PHI in logs ---------------------------

        test "malformed gateway replies fall back to legacy with warning and no collection extensions" do
          cases = [
            nil,
            { "races" => [ row("WHITE", "2106-3", nil, ien: 1) ], "ethnicities" => [] },
            { races: [ "not-a-row" ], ethnicities: [] }
          ]
          cases.each_with_index do |reply, idx|
            log = nil
            result = nil
            restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) { |_| reply }
            log = capture_log do
              result = PatientSerializer.new(build_patient(dfn: 1100 + idx, race: "WHITE", name: "DOE,SYN")).to_h
            end
            assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL)), "case #{idx}"
            assert_empty collections(result), "case #{idx}"
            assert_match(/race|ethnicity|profile/i, log, "case #{idx}")
            refute_includes log, "DOE,SYN", "case #{idx}"
            refute_includes log, (1100 + idx).to_s, "case #{idx}"
          ensure
            restore&.call
          end
        end

        # -- Rule 9: IOError and ECONNRESET --------------------------------------

        test "IOError from gateway uses legacy race without raising" do
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) { |_| raise IOError, "broken pipe" }
          result = PatientSerializer.new(build_patient(dfn: 1201, race: "WHITE")).to_h
          assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL))
          assert_empty collections(result)
        ensure
          restore&.call
        end

        test "Errno ECONNRESET from gateway uses legacy race without raising" do
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) { |_| raise Errno::ECONNRESET, "reset" }
          result = PatientSerializer.new(build_patient(dfn: 1202, race: "WHITE")).to_h
          assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL))
        ensure
          restore&.call
        end

        private

        def build_patient(attrs = {})
          Patient.new({ dfn: 1, name: "DOE,SYN", sex: "M", race: "WHITE" }.merge(attrs))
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
