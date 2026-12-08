# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # US Core race and ethnicity for one Patient serialization.
      #
      # Patient#race_ethnicity_on_file performs the gateway read, once per
      # Patient. A positive Integer DFN is required; a digit String with no
      # leading zero is accepted when that is the value that arrives. OMB
      # codes become ombCategory. Ethnicity keeps at most one: two distinct
      # candidates (OMB codes or null flavors) drop every ombCategory, and
      # detailed codes stay. A null flavor is an ombCategory only when no
      # OMB or detailed code is sent and only one distinct null flavor is
      # on file. Other CDC codes in the matching hierarchy become detailed.
      # A CDC code needs /\A\d{4}-\d\z/ and a LOINC mod-10 check digit.
      # Other Race (2131-1) and the abstract roots are never codes. A row
      # with neither a usable name nor a sendable code is ignored. A failed
      # or skipped read keeps the legacy race scalar and the text-only
      # ethnicity extension. A successful read with no ethnicity rows says
      # "Not recorded".
      class PatientRaceEthnicity
        RACE_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race"
        ETHNICITY_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity"
        COLLECTION_URL = "https://terminology.lakeraven.com/StructureDefinition/race-ethnicity-collection-method"

        # CDC Race & Ethnicity Code Set v1.0 hierarchy, classified on the
        # 4-digit prefix. Ethnicity concepts are numbered 2133-7 through
        # 2186-5 (the Hispanic or Latino subtree plus 2186-5). Race concepts
        # are 1000-9 through 2131-1, plus 2500-7 (Other Pacific Islander), the
        # one race concept numbered above the ethnicity block.
        ETHNICITY_PREFIXES = 2133..2186
        RACE_PREFIXES = 1000..2131
        OTHER_PACIFIC_ISLANDER = "2500-7"

        # Abstract roots are not usable codes: 1000-9 Race, 2133-7 Ethnicity.
        ABSTRACT_ROOTS = %w[1000-9 2133-7].freeze

        # Other Race is never emitted as a code (#1186).
        OTHER_RACE = "2131-1"

        OMB_RACE_CODES = %w[1002-5 2028-9 2054-5 2076-8 2106-3].freeze
        OMB_ETHNICITY_DISPLAYS = {
          "2135-2" => "Hispanic or Latino",
          "2186-5" => "Not Hispanic or Latino"
        }.freeze
        NULL_FLAVORS = %w[UNK ASKU].freeze
        CDC_CODE = /\A\d{4}-\d\z/

        class << self
          # The reply Hash, or nil when there is no read, the read fails, or
          # the reply is unusable. The caller caches nil.
          def read(patient)
            dfn = readable_dfn(patient.dfn)
            return unless dfn

            accept(PatientProfileGateway.race_ethnicity(dfn))
          rescue ::RpmsRpc::Error, IOError, SystemCallError => error
            warn_read(error.class.name)
          end

          private

          # A positive Integer, or a digit String with no leading zero.
          # Anything else is not a DFN and is not logged.
          def readable_dfn(value)
            case value
            when Integer then value if value.positive?
            when String then value.to_i if value.match?(/\A[1-9]\d*\z/)
            end
          end

          def accept(reply)
            return warn_read("malformed reply") unless usable_reply?(reply)

            { races: reply[:races], ethnicities: reply[:ethnicities] }
          end

          def usable_reply?(reply)
            reply.is_a?(Hash) && row_list?(reply[:races]) && row_list?(reply[:ethnicities])
          end

          def row_list?(rows)
            rows.is_a?(Array) && rows.all? { |row| usable_row?(row) }
          end

          # rpms-rpc Registration.race_ethnicity: symbol keys; :name a String
          # or nil; :hl7_value a String or nil; :method_name a String or nil;
          # :method an Integer or nil; :ien an Integer.
          def usable_row?(row)
            row.is_a?(Hash) && row.keys.all?(Symbol) &&
              (row[:name].nil? || row[:name].is_a?(String)) &&
              (row[:hl7_value].nil? || row[:hl7_value].is_a?(String)) &&
              (row[:method_name].nil? || row[:method_name].is_a?(String)) &&
              (row[:method].nil? || row[:method].is_a?(Integer)) &&
              row[:ien].is_a?(Integer)
          end

          # The class name, or "malformed reply". Never the message, the DFN,
          # or the patient's name.
          def warn_read(kind)
            Rails.logger.warn("PatientSerializer: race and ethnicity read failed (#{kind}); sending legacy race")
            nil
          end
        end

        def initialize(patient, read: true)
          @p = patient
          @read = read
        end

        def extensions
          [ race_extension, ethnicity_extension, *collection_extensions ].compact
        end

        private

        def race_extension
          items = items_for(:race)
          return legacy_race if items.empty?

          coded_extension(RACE_URL, items)
        end

        def ethnicity_extension
          return legacy_ethnicity unless read_succeeded?

          items = items_for(:ethnicity)
          return not_recorded_ethnicity if items.empty?

          coded_extension(ETHNICITY_URL, items)
        end

        def collection_extensions
          return [] unless read_succeeded?

          collections_for(:race, "race") + collections_for(:ethnicity, "ethnicity")
        end

        # Nil when this serialization must not read, and when the read found
        # nothing usable. A Hash is a successful read, including empty lists.
        def on_file
          return @on_file if defined?(@on_file)

          @on_file = @read ? @p.race_ethnicity_on_file : nil
        end

        def read_succeeded?
          @read && on_file.is_a?(Hash)
        end

        def items_for(kind)
          @items ||= {}
          @items[kind] ||= build_items(kind)
        end

        def build_items(kind)
          items = rows_for(kind).filter_map { |row| describe_row(row, kind) }
          apply_plan!(items, send_plan(kind, items))
          items
        end

        def rows_for(kind)
          data = on_file
          return [] unless data

          kind == :race ? data[:races] : data[:ethnicities]
        end

        def describe_row(row, kind)
          name = usable_text(row[:name])
          code = hl7_code(row)
          slot = category(code, kind)
          coding = coding_for(code, kind, slot)
          return unless name || coding

          row_facts(name || code_label(coding, code), coding, slot, usable_text(row[:method_name]))
        end

        def row_facts(text, coding, slot, method)
          { text: text, coding: coding, slot: slot, method_name: method }
        end

        def usable_text(value)
          return unless value.is_a?(String)

          text = value.strip
          text unless text.empty?
        end

        def hl7_code(row)
          value = row[:hl7_value]
          value.is_a?(String) ? value.strip : ""
        end

        # :omb, :detailed, :null, or :text. Null flavors are decided later.
        def category(code, kind)
          return :null if NULL_FLAVORS.include?(code)
          return :text unless cdc_code?(code, kind)

          omb_code?(code, kind) ? :omb : :detailed
        end

        def cdc_code?(code, kind)
          code.match?(CDC_CODE) && check_digit?(code) && placed_code?(code, kind)
        end

        # LOINC mod-10 over the four base digits: from the right, double the
        # rightmost and every second digit leftward, subtract 9 from a product
        # over 9, and the check digit is (10 - sum % 10) % 10.
        def check_digit?(code)
          total = luhn_sum(code[0, 4])
          code[-1].to_i == ((10 - (total % 10)) % 10)
        end

        def luhn_sum(digits)
          digits.reverse.chars.each_with_index.sum { |char, index| luhn_digit(char.to_i, index.even?) }
        end

        def luhn_digit(digit, double)
          product = double ? digit * 2 : digit
          product > 9 ? product - 9 : product
        end

        def placed_code?(code, kind)
          code != OTHER_RACE && !ABSTRACT_ROOTS.include?(code) && hierarchy?(code, kind)
        end

        def hierarchy?(code, kind)
          prefix = code[0, 4].to_i
          return ETHNICITY_PREFIXES.cover?(prefix) if kind == :ethnicity

          RACE_PREFIXES.cover?(prefix) || code == OTHER_PACIFIC_ISLANDER
        end

        def omb_code?(code, kind)
          kind == :ethnicity ? OMB_ETHNICITY_DISPLAYS.key?(code) : OMB_RACE_CODES.include?(code)
        end

        def coding_for(code, kind, slot)
          case slot
          when :null then null_coding(code)
          when :omb then omb_coding(code, kind)
          when :detailed then { system: code_system, code: code }
          end
        end

        def null_coding(code)
          coding(null_system, code, mapped_display(code, null_system))
        end

        def omb_coding(code, kind)
          display = kind == :ethnicity ? OMB_ETHNICITY_DISPLAYS[code] : mapped_display(code, code_system)
          coding(code_system, code, display)
        end

        def coding(system, code, display)
          result = { system: system, code: code }
          result[:display] = display if display
          result
        end

        def code_label(coding, code)
          coding[:display].presence || code
        end

        # Ethnicity ombCategory is 0..1. Null flavors count as candidates, so
        # a null flavor beside an OMB code drops both. A lone null flavor is
        # sent only when no OMB or detailed code is sent.
        def send_plan(kind, items)
          omb = codes_for(items, :omb)
          detailed = codes_for(items, :detailed)
          nulls = codes_for(items, :null)
          omb, nulls = without_ethnicity_conflict(omb, nulls) if kind == :ethnicity
          { omb: omb, detailed: detailed, null: lone_null(nulls, omb, detailed) }
        end

        def codes_for(items, slot)
          items.filter_map { |item| item[:coding][:code] if item[:slot] == slot }.uniq
        end

        def without_ethnicity_conflict(omb, nulls)
          (omb + nulls).uniq.size > 1 ? [ [], [] ] : [ omb, nulls ]
        end

        def lone_null(nulls, omb, detailed)
          return unless nulls.one? && omb.empty? && detailed.empty?

          nulls.first
        end

        def apply_plan!(items, plan)
          items.each { |item| item[:sent] = sent?(item, plan) }
        end

        def sent?(item, plan)
          code = item.dig(:coding, :code)
          return false unless code

          case item[:slot]
          when :omb then plan[:omb].include?(code)
          when :detailed then plan[:detailed].include?(code)
          when :null then plan[:null] == code
          else false
          end
        end

        def coded_extension(url, items)
          { url: url, extension: code_extensions(items) + [ text_sub(items) ] }
        end

        def code_extensions(items)
          slot_subs(items, %i[omb null], "ombCategory") + slot_subs(items, [ :detailed ], "detailed")
        end

        def slot_subs(items, slots, url)
          seen = {}
          items.filter_map do |item|
            next unless item[:sent] && slots.include?(item[:slot])

            code = item[:coding][:code]
            next if seen[code]

            seen[code] = true
            { url: url, valueCoding: item[:coding] }
          end
        end

        def text_sub(items)
          { url: "text", valueString: items.map { |item| item[:text] }.uniq.join(", ") }
        end

        def collections_for(kind, label)
          items_for(kind).filter_map { |item| collection_for(label, item) }
        end

        def collection_for(label, item)
          value = collection_value(item)
          return unless item[:method_name] && value

          { url: COLLECTION_URL, extension: collection_subs(label, value, item[:method_name]) }
        end

        # A sent coding, or the text that row contributed. Nothing when the
        # value would be blank: no collection-method extension is emitted.
        def collection_value(item)
          return item[:coding] if item[:sent]

          item[:text].presence
        end

        def collection_subs(label, value, method)
          [
            { url: "kind", valueCode: label },
            value_extension(value),
            { url: "method", valueString: method }
          ]
        end

        def value_extension(value)
          if value.is_a?(Hash)
            { url: "value", valueCoding: value }
          else
            { url: "value", valueString: value }
          end
        end

        # Displays already published by RACE_CODE_MAP. Nothing is invented here.
        def mapped_display(code, system)
          PatientSerializer::RACE_CODE_MAP.each_value.find { |mapping|
            mapping[:system] == system && mapping[:code] == code
          }&.dig(:display)
        end

        def code_system
          PatientSerializer::RACE_CODE_SYSTEM
        end

        def null_system
          PatientSerializer::NULL_FLAVOR_SYSTEM
        end

        def not_recorded_ethnicity
          {
            url: ETHNICITY_URL,
            extension: [ { url: "text", valueString: "Not recorded" } ]
          }
        end

        # Today's builder. RACE_CODE_MAP :text overrides apply only here.
        def legacy_race
          return if @p.race.blank?

          race_upper = @p.race.upcase.strip
          mapped = PatientSerializer::RACE_CODE_MAP[race_upper]
          sub_extensions = []

          if mapped
            sub_extensions << {
              url: "ombCategory",
              valueCoding: {
                system: mapped[:system],
                code: mapped[:code],
                display: mapped[:display]
              }
            }
            sub_extensions << { url: "text", valueString: mapped[:text] || mapped[:display] }
          else
            sub_extensions << { url: "text", valueString: @p.race }
          end

          { url: RACE_URL, extension: sub_extensions }
        end

        def legacy_ethnicity
          {
            url: ETHNICITY_URL,
            extension: [
              { url: "text", valueString: "Unknown" }
            ]
          }
        end
      end
    end
  end
end
