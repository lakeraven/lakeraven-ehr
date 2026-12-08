# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class PatientRaceEthnicityMalformedRowsTest < ActiveSupport::TestCase
        RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"
        ETH_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity"
        COLLECTION_URL = "https://terminology.lakeraven.com/StructureDefinition/race-ethnicity-collection-method"

        test "string-keyed ethnicity row beside valid coded race takes failed-read path" do
          valid_race = { ien: 1, name: "WHITE", method: 1, method_name: "OBSERVER", hl7_value: "2106-3" }
          string_ethnicity = {
            "name" => "NOT HISPANIC OR LATINO",
            "hl7_value" => "2186-5",
            "method_name" => "OBSERVER"
          }
          gateway_reply = { races: [ valid_race ], ethnicities: [ string_ethnicity ] }
          assert_malformed_reply_fails_closed(dfn: 2001, gateway_reply: gateway_reply)
        end

        test "ethnicity row with integer name takes failed-read path" do
          gateway_reply = {
            races: [],
            ethnicities: [ { ien: 1, name: 5, method: nil, method_name: nil, hl7_value: "2186-5" } ]
          }
          assert_malformed_reply_fails_closed(dfn: 2002, gateway_reply: gateway_reply)
        end

        test "race row with integer hl7_value takes failed-read path" do
          gateway_reply = {
            races: [ { ien: 1, name: "WHITE", method: nil, method_name: nil, hl7_value: 2186 } ],
            ethnicities: []
          }
          assert_malformed_reply_fails_closed(dfn: 2003, gateway_reply: gateway_reply)
        end

        test "race row with array method_name takes failed-read path" do
          gateway_reply = {
            races: [ { ien: 1, name: "WHITE", method: 1, method_name: %w[OBSERVER], hl7_value: "2106-3" } ],
            ethnicities: []
          }
          assert_malformed_reply_fails_closed(dfn: 2004, gateway_reply: gateway_reply)
        end

        test "rows with legitimate nil fields and blank method_name are not malformed" do
          gateway_reply = {
            races: [
              { ien: 1, name: "WHITE", method: nil, method_name: nil, hl7_value: nil },
              { ien: 2, name: "GUATEMALAN", method: 1, method_name: "", hl7_value: "1735-0" }
            ],
            ethnicities: []
          }
          log = nil
          result = nil
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) { |_| gateway_reply }
          log = capture_log do
            result = PatientSerializer.new(build_patient(dfn: 2005, race: "WHITE")).to_h
          end
          race = extension(result, RACE_URL)
          assert_includes race_text(race).upcase, "WHITE"
          refute_includes log, "malformed reply"
          refute_match(/race and ethnicity read failed/i, log)
        ensure
          restore&.call
        end

        private

        def assert_malformed_reply_fails_closed(dfn:, gateway_reply:)
          log = nil
          result = nil
          restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) { |_| gateway_reply }
          log = capture_log do
            result = PatientSerializer.new(build_patient(dfn: dfn, race: "WHITE", name: "DOE,SYN")).to_h
          end
          race = extension(result, RACE_URL)
          assert_equal [ "2106-3" ], omb_codes(race)
          eth = extension(result, ETH_URL)
          refute_equal "Not recorded", eth_text(eth)
          assert_empty omb_codes(eth) + detailed_codes(eth)
          assert_empty collections(result)
          assert_includes log, "malformed reply"
          refute_includes log, dfn.to_s
          refute_includes log, "DOE,SYN"
        ensure
          restore&.call
        end

        def build_patient(attrs = {})
          Patient.new({ dfn: 1, name: "DOE,SYN", sex: "M", race: "WHITE" }.merge(attrs))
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
