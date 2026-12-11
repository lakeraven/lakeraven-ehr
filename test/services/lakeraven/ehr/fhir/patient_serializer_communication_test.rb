# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class PatientSerializerCommunicationTest < ActiveSupport::TestCase
        INTERPRETER_URL = "http://hl7.org/fhir/StructureDefinition/patient-interpreterRequired"
        RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"
        ETH_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity"
        TRIBAL_URL = "http://hl7.org/fhir/us/core/StructureDefinition/tribal-affiliation"
        LANG_A_IEN = 990_001
        LANG_B_IEN = 990_002
        LANG_C_IEN = 990_003
        ENGLISH_IEN = 990_144

        test "primary and preferred with the same IEN appear once in communication" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: lang(LANG_A_IEN, "SAMPLELANG A"),
            interpreter: "Y",
            proficiency: "W",
            others: []
          }
          result, = serialize_languages(dfn: 41, on_file: on_file)

          assert_equal 1, communications(result).size
          entry = communications(result).sole
          assert_equal({ text: "SAMPLELANG A" }, entry[:language])
          assert_equal true, entry[:preferred]
        end

        test "communication emits one entry per distinct language IEN deduplicating primary preferred and others" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: lang(LANG_B_IEN, "SAMPLELANG B"),
            interpreter: "N",
            proficiency: "W",
            others: [ lang(LANG_A_IEN, "SAMPLELANG A"), lang(LANG_C_IEN, "SAMPLELANG C") ]
          }
          result, = serialize_languages(dfn: 42, on_file: on_file)

          texts = communications(result).map { |entry| entry.dig(:language, :text) }
          assert_equal [ "SAMPLELANG A", "SAMPLELANG B", "SAMPLELANG C" ], texts
          assert_equal 3, communications(result).size
        end

        test "communication order is primary then preferred then others in on-file order without sorting" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_C_IEN, "SAMPLELANG C"),
            preferred: lang(LANG_B_IEN, "SAMPLELANG B"),
            interpreter: "N",
            proficiency: nil,
            others: [ lang(LANG_A_IEN, "SAMPLELANG A"), lang(LANG_C_IEN, "SAMPLELANG C") ]
          }
          result, = serialize_languages(dfn: 49, on_file: on_file)

          assert_equal(
            [ "SAMPLELANG C", "SAMPLELANG B", "SAMPLELANG A" ],
            communications(result).map { |entry| entry.dig(:language, :text) }
          )
        end

        test "communication language is text only with no coding invented" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: nil,
            interpreter: "U",
            proficiency: nil,
            others: []
          }
          result, = serialize_languages(dfn: 43, on_file: on_file)

          entry = communication_for_text(result, "SAMPLELANG A")
          refute_nil entry
          assert_equal({ text: "SAMPLELANG A" }, entry[:language])
          refute entry[:language].key?(:coding)
          refute result.to_json.match?(/urn:ietf:bcp:47/i)
        end

        test "preferred true is set only on the entry for the recorded preferred language IEN" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: lang(LANG_B_IEN, "SAMPLELANG B"),
            interpreter: "Y",
            proficiency: "NW",
            others: []
          }
          result, = serialize_languages(dfn: 44, on_file: on_file)

          preferred_entries = communications(result).select { |entry| entry[:preferred] }
          assert_equal 1, preferred_entries.size
          assert_equal "SAMPLELANG B", preferred_entries.first.dig(:language, :text)
          refute communication_for_text(result, "SAMPLELANG A").key?(:preferred)
        end

        test "no preferred key when no preferred language is recorded on file" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: nil,
            interpreter: "N",
            proficiency: "VW",
            others: [ lang(ENGLISH_IEN, "ENGLISH") ]
          }
          result, = serialize_languages(dfn: 45, on_file: on_file)

          assert_equal 2, communications(result).size
          communications(result).each do |entry|
            refute entry.key?(:preferred), "unexpected preferred on #{entry.inspect}"
          end
        end

        test "communication entries never carry preferred false" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: lang(LANG_B_IEN, "SAMPLELANG B"),
            interpreter: "N",
            proficiency: nil,
            others: []
          }
          result, = serialize_languages(dfn: 46, on_file: on_file)

          assert_equal 2, communications(result).size
          communications(result).each do |entry|
            refute_equal false, entry[:preferred]
          end
        end

        test "interpreter Y emits patient-interpreterRequired extension with valueBoolean true" do
          result, = serialize_languages(
            dfn: 47,
            on_file: interpreter_on_file("Y")
          )

          ext = interpreter_extension(result)
          refute_nil ext
          assert_equal INTERPRETER_URL, ext[:url]
          assert_equal true, ext[:valueBoolean]
        end

        test "interpreter N emits patient-interpreterRequired extension with valueBoolean false" do
          result, = serialize_languages(
            dfn: 48,
            on_file: interpreter_on_file("N")
          )

          ext = interpreter_extension(result)
          refute_nil ext
          assert_equal false, ext[:valueBoolean]
        end

        test "interpreter U nil or missing omits patient-interpreterRequired extension" do
          { 70 => "U", 71 => nil }.each do |dfn, value|
            result, = serialize_languages(dfn: dfn, on_file: interpreter_on_file(value))
            assert_nil interpreter_extension(result), "interpreter #{value.inspect} should omit extension"
          end

          on_file = interpreter_on_file("N")
          on_file.delete(:interpreter)
          result, = serialize_languages(dfn: 72, on_file: on_file)
          assert_nil interpreter_extension(result), "missing interpreter should omit extension"
        end

        test "only exact interpreter Y and N emit patient-interpreterRequired extension" do
          omit_values = [ "y", "YES", "NOT ASKED", "No", true, false, "" ]
          omit_values.each_with_index do |value, idx|
            result, = serialize_languages(dfn: 80 + idx, on_file: interpreter_on_file(value))
            assert_nil interpreter_extension(result), "interpreter #{value.inspect} should omit extension"
          end

          result_y, = serialize_languages(dfn: 90, on_file: interpreter_on_file("Y"))
          assert_equal true, interpreter_extension(result_y)[:valueBoolean]

          result_n, = serialize_languages(dfn: 91, on_file: interpreter_on_file("N"))
          assert_equal false, interpreter_extension(result_n)[:valueBoolean]
        end

        test "empty languages on file omits communication and interpreter extension" do
          result, = serialize_languages(dfn: 51, on_file: {})

          assert_equal [ { args: [ 51 ], kwargs: {} } ], normalize_language_calls(language_calls_for(51))
          refute result.key?(:communication)
          assert_nil interpreter_extension(result)
        end

        test "languages read failure omits communication and interpreter without raising" do
          stub_race_ethnicity_empty
          failures = {
            52 => RpmsRpc::Client::RpcError.new("SECRET-LANG-52"),
            57 => IOError.new("broken pipe"),
            58 => Errno::ECONNRESET.new("connection reset by peer - SAMPLELANG")
          }
          failures.each do |dfn, error|
            patient = build_patient(dfn: dfn)
            baseline = build_patient(dfn: dfn).to_fhir(race_ethnicity: false).except(:communication)
            RpmsStandIn.answer(PatientProfileGateway, :languages, dfn) { |_| raise error }

            result = nil
            assert_nothing_raised { result = patient.to_fhir }

            assert_equal 1, language_calls_for(dfn).size
            refute result.key?(:communication)
            assert_nil interpreter_extension(result)
            assert_equal baseline[:id], result[:id]
            assert_equal baseline[:gender], result[:gender]
            assert_equal baseline[:name], result[:name]
          end
        end

        test "languages read failure and malformed reply log warn without PHI" do
          stub_race_ethnicity_empty
          patient = build_patient(dfn: 73, name: "GATE,LANGREAD")
          RpmsStandIn.answer(PatientProfileGateway, :languages, 73) { |_| raise RpmsRpc::Client::RpcError, "SECRET-LANG-52" }

          log = capture_log { patient.to_fhir }

          warn_line = log.lines.grep(/languages read failed/i).sole
          assert_match(/\ARpmsRpc::Client::RpcError|malformed reply\z/, warn_kind(warn_line))
          refute_includes log, "SECRET-LANG-52"
          refute_includes log, "73"
          refute_includes log, "GATE,LANGREAD"
          refute_includes log, "SAMPLELANG"

          malformed = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG ONFILE"),
            preferred: nil,
            interpreter: "Y",
            proficiency: nil
          }
          patient_malformed = build_patient(dfn: 74, name: "GATE,MALFORMED")
          RpmsStandIn.answer(PatientProfileGateway, :languages, 74, with: malformed)

          log_malformed = capture_log { patient_malformed.to_fhir }

          warn_malformed = log_malformed.lines.grep(/languages read failed/i).sole
          assert_includes warn_malformed, "malformed reply"
          refute_includes log_malformed, "74"
          refute_includes log_malformed, "GATE,MALFORMED"
          refute_includes log_malformed, "SAMPLELANG ONFILE"
        end

        test "unusable languages reply shape omits communication and interpreter extension" do
          [ nil, "not-a-hash", [] ].each_with_index do |reply, idx|
            result, = serialize_languages(dfn: 60 + idx, on_file: reply)

            assert_equal 1, normalize_language_calls(language_calls_for(60 + idx)).size, "case #{idx}"
            refute result.key?(:communication), "case #{idx}"
            assert_nil interpreter_extension(result), "case #{idx}"
          end
        end

        test "malformed non-empty languages reply omits communication and interpreter extension" do
          base = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: nil,
            interpreter: "Y",
            proficiency: nil
          }
          cases = [
            base.except(:others),
            base.merge(others: nil),
            base.merge(others: "x"),
            {
              "primary" => lang(LANG_A_IEN, "SAMPLELANG A"),
              "preferred" => nil,
              "interpreter" => "Y",
              "others" => []
            }
          ]
          cases.each_with_index do |reply, idx|
            result, = serialize_languages(dfn: 61 + idx, on_file: reply)

            refute result.key?(:communication), "case #{idx}"
            assert_nil interpreter_extension(result), "case #{idx}"
          end
        end

        test "malformed language rows are dropped without guessing replacements" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: nil,
            interpreter: "U",
            proficiency: nil,
            others: [
              { ien: "not-integer", name: "SAMPLELANG BAD" },
              { ien: 0, name: "SAMPLELANG ZERO" },
              { ien: -1, name: "SAMPLELANG NEG" },
              { ien: "12", name: "SAMPLELANG STRINGIEN" },
              { ien: LANG_B_IEN, name: "" },
              lang(LANG_C_IEN, "SAMPLELANG C")
            ]
          }
          result, = serialize_languages(dfn: 53, on_file: on_file)

          texts = communications(result).map { |entry| entry.dig(:language, :text) }
          assert_equal [ "SAMPLELANG A", "SAMPLELANG C" ], texts
        end

        test "invalid UTF-8 language name is dropped and remaining rows serialize to JSON without raising" do
          invalid_name = "SAMPLELANG \xFF".dup.force_encoding("UTF-8")
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, invalid_name),
            preferred: nil,
            interpreter: "N",
            proficiency: nil,
            others: [ lang(LANG_B_IEN, "SAMPLELANG B") ]
          }
          stub_race_ethnicity_empty
          RpmsStandIn.answer(PatientProfileGateway, :languages, 75, with: on_file)
          patient = build_patient(dfn: 75)

          result = nil
          assert_nothing_raised { result = patient.to_fhir }
          texts = communications(result).map { |entry| entry.dig(:language, :text) }
          assert_equal [ "SAMPLELANG B" ], texts
          assert_nothing_raised { result.to_json }
        end

        test "communication language text is not aliased to the cached languages reply" do
          primary_name = +"SAMPLELANG A"
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, primary_name),
            preferred: nil,
            interpreter: "N",
            proficiency: nil,
            others: []
          }
          stub_race_ethnicity_empty
          RpmsStandIn.answer(PatientProfileGateway, :languages, 76, with: on_file)
          patient = build_patient(dfn: 76)

          first = patient.to_fhir
          expected = first[:communication][0][:language][:text].dup
          begin
            first[:communication][0][:language][:text] << "X"
          rescue FrozenError
            # A frozen emitted string still must not couple later serialization to a prior mutation attempt.
          end

          second = patient.to_fhir
          assert_equal expected, second[:communication][0][:language][:text]
          assert_equal "SAMPLELANG A", patient.languages_on_file[:primary][:name]
        end

        test "race tribal and interpreter extensions keep order with interpreterRequired appended last" do
          race_on_file = {
            races: [ profile_row("WHITE", "2106-3", "SELF IDENTIFICATION", ien: 14) ],
            ethnicities: []
          }
          tribal = "EXNH-77001"
          RpmsStandIn.answer(PatientProfileGateway, :race_ethnicity, with: race_on_file)
          RpmsStandIn.answer(PatientProfileGateway, :languages, 771, with: {})
          baseline_urls = extension_urls(
            PatientSerializer.new(build_patient(dfn: 771, tribal_enrollment_number: tribal)).to_h
          )
          language_on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: nil,
            interpreter: "Y",
            proficiency: nil,
            others: []
          }
          RpmsStandIn.answer(PatientProfileGateway, :languages, 77, with: language_on_file)
          patient = build_patient(dfn: 77, tribal_enrollment_number: tribal)

          result = PatientSerializer.new(patient).to_h
          urls = extension_urls(result)

          assert_equal baseline_urls + [ INTERPRETER_URL ], urls
          assert_includes urls, RACE_URL
          assert_includes urls, ETH_URL
          assert_includes urls, TRIBAL_URL
          assert_equal INTERPRETER_URL, urls.last
          assert_equal [ "2106-3" ], omb_codes(extension(result, RACE_URL))
        end

        test "to_fhir race_ethnicity false does not call PatientProfileGateway languages" do
          stub_race_ethnicity_empty
          RpmsStandIn.answer(PatientProfileGateway, :languages, 54, with: interpreter_on_file("Y"))

          patient = build_patient(dfn: 54)
          patient.to_fhir(race_ethnicity: false)

          assert_empty RpmsStandIn.calls(PatientProfileGateway, :languages)
        end

        test "languages on file are read at most once per patient across repeated to_fhir" do
          stub_race_ethnicity_empty
          RpmsStandIn.answer(PatientProfileGateway, :languages, 55, with: interpreter_on_file("N"))

          patient = build_patient(dfn: 55)
          patient.to_fhir
          patient.to_fhir

          assert_equal 1, language_calls_for(55).size
        end

        test "non English primary keeps RPMS language text without preferred or interpreter extension" do
          on_file = {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: nil,
            interpreter: "U",
            proficiency: nil,
            others: []
          }
          result, = serialize_languages(dfn: 56, on_file: on_file)

          assert_equal 1, communications(result).size
          entry = communications(result).sole
          assert_equal({ text: "SAMPLELANG A" }, entry[:language])
          refute entry.key?(:preferred)
          assert_nil interpreter_extension(result)
        end

        private

        def build_patient(attrs = {})
          Patient.new({ dfn: 1, name: "SYNTH,PATIENT", sex: "M", race: "WHITE" }.merge(attrs))
        end

        def lang(ien, name)
          { ien: ien, name: name }
        end

        def interpreter_on_file(interpreter)
          {
            date: "DEC 11,2026",
            primary: lang(LANG_A_IEN, "SAMPLELANG A"),
            preferred: lang(LANG_A_IEN, "SAMPLELANG A"),
            interpreter: interpreter,
            proficiency: "W",
            others: []
          }
        end

        def serialize_languages(dfn:, on_file:)
          stub_race_ethnicity_empty
          RpmsStandIn.answer(PatientProfileGateway, :languages, dfn, with: on_file)
          patient = build_patient(dfn: dfn)
          result = PatientSerializer.new(patient).to_h
          dfn_calls = language_calls_for(dfn)
          assert_equal 1, normalize_language_calls(dfn_calls).size if on_file.is_a?(Hash) && on_file.any?
          [ result, dfn_calls ]
        end

        def stub_race_ethnicity_empty
          RpmsStandIn.answer(PatientProfileGateway, :race_ethnicity, with: { races: [], ethnicities: [] })
        end

        def communications(result)
          result[:communication] || []
        end

        def communication_for_text(result, text)
          communications(result).find { |entry| entry.dig(:language, :text) == text }
        end

        def interpreter_extension(result)
          (result[:extension] || []).find { |ext| ext[:url] == INTERPRETER_URL }
        end

        def normalize_language_calls(calls)
          calls.map { |call| { args: call[:args].map(&:to_i), kwargs: call[:kwargs] } }
        end

        def language_calls_for(dfn)
          RpmsStandIn.calls(PatientProfileGateway, :languages).select { |call| call[:args].first.to_i == dfn.to_i }
        end

        def profile_row(name, hl7_value, method_name, ien:)
          { ien: ien, name: name, method: 1, method_name: method_name, hl7_value: hl7_value }
        end

        def extension(result, url)
          (result[:extension] || []).find { |ext| ext[:url] == url }
        end

        def extension_urls(result)
          (result[:extension] || []).map { |ext| ext[:url] }
        end

        def subs(ext)
          ext[:extension] || []
        end

        def omb_codes(ext)
          return [] unless ext

          subs(ext).select { |e| e[:url] == "ombCategory" }.map { |e| e.dig(:valueCoding, :code) }
        end

        def warn_kind(log_line)
          log_line[/\(([^)]+)\)/, 1]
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
