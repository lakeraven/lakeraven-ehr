# frozen_string_literal: true

require "bigdecimal"

module Lakeraven
  module EHR
    # One test result of a released lab specimen (#1337), as RPMS's LAB DATA
    # gave it through RpmsRpc::Lab.results: the test name, the value, units
    # and reference range as text, RPMS's own abnormal flag, and the LOINC
    # when the test has one. What RPMS did not give stays nil.
    #
    # The flag is RPMS's: H and L, and H* and L* for a critical value. The
    # label names those; any other flag is shown as it came, and is still
    # abnormal (a flag RPMS set is never hidden, and none is invented).
    #
    # As FHIR it is one R4 laboratory Observation (to_fhir_observation), and
    # from_fhir_observation reads one back, so a page can render exactly
    # what came back through the Part 2 egress seam.
    #
    # A plain number is a valueQuantity whose value is a JSON number, and
    # the exact text RPMS recorded ("1.50", "0.00001") rides on that value
    # as the standard rendered-value extension; read back, the value is
    # that text when it is still the same number as the value (a filter
    # that changed the value changed what is shown), else the number
    # written out without an exponent. Any other value (a word, a
    # comparator value such as ">500", or a number a JSON number cannot
    # carry exactly, such as one too large for a Float) is a valueString as
    # RPMS gave it, and units RPMS gave with it are kept on the
    # Observation's lab-result-units extension so the page still shows
    # them; they are read back only with that valueString.
    class LabResult
      FLAG_LABELS = { "H" => "High", "L" => "Low", "H*" => "Critical high", "L*" => "Critical low" }.freeze

      # RPMS flag -> v3 ObservationInterpretation code.
      INTERPRETATION_CODES = { "H" => "H", "L" => "L", "H*" => "HH", "L*" => "LL" }.freeze
      INTERPRETATION_DISPLAYS = { "H" => "High", "L" => "Low", "HH" => "Critical high", "LL" => "Critical low" }.freeze

      CATEGORY_SYSTEM = "http://terminology.hl7.org/CodeSystem/observation-category"
      INTERPRETATION_SYSTEM = "http://terminology.hl7.org/CodeSystem/v3-ObservationInterpretation"
      LOINC_SYSTEM = "http://loinc.org"
      RENDERED_VALUE_URL = "http://hl7.org/fhir/StructureDefinition/rendered-value"
      UNITS_EXTENSION_URL = "https://lakeraven.dev/fhir/StructureDefinition/lab-result-units"

      # A plain number, as RPMS writes one: "182", "4.1", "-2", ".5". A value
      # with a comparator (">500") or a word ("POS") is not one.
      NUMBER = /\A-?(?:\d+(?:\.\d+)?|\.\d+)\z/

      attr_reader :name, :value, :units, :reference_range, :flag, :loinc

      def initialize(name:, value: nil, units: nil, reference_range: nil, flag: nil, loinc: nil)
        @name = name
        @value = value
        @units = units
        @reference_range = reference_range
        @flag = flag
        @loinc = loinc
      end

      # The Observation read back out of a (filtered) FHIR payload, string or
      # symbol keys. Only what the Observation carries is read.
      def self.from_fhir_observation(resource)
        FhirReader.new(resource).lab_result
      end

      def flag_label
        return nil if flag.blank?

        FLAG_LABELS.fetch(flag, flag)
      end

      def abnormal? = flag.present?

      # One R4 laboratory Observation. id is the caller's (unique within the
      # page); collected_at and released_at are the specimen's.
      def to_fhir_observation(id:, dfn:, collected_at:, released_at:, specimen: nil)
        {
          resourceType: "Observation",
          id: id,
          status: "final",
          category: [ { coding: [ { system: CATEGORY_SYSTEM, code: "laboratory", display: "Laboratory" } ] } ],
          code: fhir_code,
          subject: { reference: "Patient/#{dfn}" },
          effectiveDateTime: collected_at&.iso8601,
          issued: released_at&.iso8601,
          specimen: (specimen.present? ? { display: specimen } : nil),
          **fhir_value,
          extension: fhir_units_extension,
          interpretation: fhir_interpretation,
          referenceRange: (reference_range.present? ? [ { text: reference_range } ] : nil)
        }.compact
      end

      private

      def fhir_code
        code = { text: name }
        code[:coding] = [ { system: LOINC_SYSTEM, code: loinc } ] if loinc.present?
        code
      end

      def fhir_value
        return {} if value.blank?
        return { valueString: value.to_s } unless numeric?

        rendered = { extension: [ { url: RENDERED_VALUE_URL, valueString: value.to_s } ] }
        { valueQuantity: { value: number(value.to_s), _value: rendered, unit: units.presence }.compact }
      end

      def numeric? = !number(value.to_s).nil?

      # Units RPMS gave with a value that is not a quantity.
      def fhir_units_extension
        return nil if value.blank? || numeric? || units.blank?

        [ { url: UNITS_EXTENSION_URL, valueString: units } ]
      end

      # The JSON number for a plain number's text, or nil when the text is
      # not one or no finite Float carries it exactly ("9" * 400 + ".5" is
      # Infinity; 21 significant digits round).
      def number(text)
        return nil unless text.match?(NUMBER)
        return Integer(text, 10) unless text.include?(".")

        float = Float(text.sub(/\A(-?)\./, '\10.'))
        float if float.finite? && BigDecimal(float.to_s) == BigDecimal(text.sub(/\A(-?)\./, '\10.'))
      end

      def fhir_interpretation
        return nil if flag.blank?

        code = INTERPRETATION_CODES[flag]
        return [ { text: flag } ] unless code

        [ { coding: [ { system: INTERPRETATION_SYSTEM, code: code, display: INTERPRETATION_DISPLAYS[code] } ] } ]
      end

      # Reads a LabResult back from an Observation, whichever key type it
      # carries. A flag is RPMS's again: a known interpretation code maps
      # back to its RPMS flag, an interpretation given as text is that text.
      class FhirReader
        RPMS_FLAGS = INTERPRETATION_CODES.invert.freeze

        def initialize(resource)
          @resource = resource
        end

        def lab_result
          quantity = value_at(@resource, "valueQuantity")
          LabResult.new(
            name: string(value_at(value_at(@resource, "code"), "text")),
            value: observed_value(quantity),
            units: units(quantity),
            reference_range: string(value_at(first(value_at(@resource, "referenceRange")), "text")),
            flag: flag,
            loinc: loinc
          )
        end

        private

        # After its comparator, the text RPMS recorded when the value
        # carries it and it is still that same number, else the number
        # written out in full (never "1.0e-05"). Text that disagrees with
        # the value is stale: what is shown is what the filter returned.
        def observed_value(quantity)
          number = value_at(quantity, "value")
          return string(value_at(@resource, "valueString")) unless number.is_a?(Numeric)

          rendered = extension_string(value_at(quantity, "_value"), RENDERED_VALUE_URL)
          rendered = nil unless same_number?(rendered, number)
          "#{string(value_at(quantity, 'comparator'))}#{rendered || plain(number)}"
        end

        def same_number?(text, number)
          return false unless text&.match?(NUMBER)

          expected = decimal(number)
          !expected.nil? && BigDecimal(text.sub(/\A(-?)\./, '\10.')) == expected
        end

        def decimal(number)
          return nil if number.is_a?(Float) && !number.finite?

          BigDecimal(number.is_a?(Float) ? number.to_s : number, 0)
        rescue ArgumentError, TypeError
          nil
        end

        def plain(number)
          return BigDecimal(number.to_s).to_s("F") if number.is_a?(Float) && number.finite?
          return number.to_s("F") if number.is_a?(BigDecimal) && number.finite?

          number.to_s
        end

        # A quantity's own unit; for a text value, the units extension, but
        # only while that text value is there to go with it.
        def units(quantity)
          return string(value_at(quantity, "unit")) if quantity.is_a?(Hash)
          return nil unless string(value_at(@resource, "valueString"))

          extension_string(@resource, UNITS_EXTENSION_URL)
        end

        def extension_string(element, url)
          extension = Array(value_at(element, "extension")).find { |e| value_at(e, "url") == url }
          string(value_at(extension, "valueString"))
        end

        def flag
          interpretation = first(value_at(@resource, "interpretation"))
          codes = Array(value_at(interpretation, "coding")).filter_map do |coding|
            value_at(coding, "code") if value_at(coding, "system") == INTERPRETATION_SYSTEM
          end
          known = codes.filter_map { |code| RPMS_FLAGS[code] }.first
          known || string(value_at(interpretation, "text")) || codes.first.presence
        end

        def loinc
          coding = Array(value_at(value_at(@resource, "code"), "coding")).find do |c|
            value_at(c, "system") == LOINC_SYSTEM
          end
          string(value_at(coding, "code"))
        end

        def first(value) = value.is_a?(Array) ? value.first : value

        def string(value) = value.is_a?(String) && !value.empty? ? value : nil

        def value_at(object, key)
          return nil unless object.is_a?(Hash)
          return object[key] if object.key?(key)

          object[key.to_sym]
        end
      end
      private_constant :FhirReader
    end
  end
end
