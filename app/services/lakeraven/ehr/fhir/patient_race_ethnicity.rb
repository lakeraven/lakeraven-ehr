# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # US Core race and ethnicity for one Patient serialization.
      #
      # PatientProfileGateway.race_ethnicity is read once, and only when the
      # patient has a DFN. OMB and null-flavor codes become ombCategory, other
      # CDC codes in the matching hierarchy become detailed, and everything
      # else is text. Other Race (2131-1) is never a code. A failed or unusable
      # read keeps the legacy Patient#race scalar and the text-only ethnicity
      # extension, and records no collection method.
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

        def initialize(patient)
          @p = patient
        end

        def extensions
          [ race_extension, ethnicity_extension, *collection_extensions ].compact
        end

        private

        def race_extension
          return legacy_race if described(:race).empty?

          coded_extension(RACE_URL, :race)
        end

        def ethnicity_extension
          return legacy_ethnicity if described(:ethnicity).empty?

          coded_extension(ETHNICITY_URL, :ethnicity)
        end

        def collection_extensions
          return [] unless profile

          collection_rows(:race, "race") + collection_rows(:ethnicity, "ethnicity")
        end

        # Once per serialization. A missing DFN is not a failed read.
        def profile
          return @profile if @profile_loaded

          @profile_loaded = true
          @profile = read_profile
        end

        # RpmsRpc::Error, IOError, and SystemCallError are the gateway's own
        # convention. StandardError stays unrescued.
        def read_profile
          return unless @p.dfn.present?

          accept_reply(PatientProfileGateway.race_ethnicity(@p.dfn))
        rescue ::RpmsRpc::Error, IOError, SystemCallError => error
          failed_read(error.class.name)
        end

        def accept_reply(reply)
          return failed_read("malformed reply") unless usable_reply?(reply)

          { races: reply[:races], ethnicities: reply[:ethnicities] }
        end

        def usable_reply?(reply)
          return false unless reply.is_a?(Hash)

          races = reply[:races]
          ethnicities = reply[:ethnicities]
          races.is_a?(Array) && ethnicities.is_a?(Array) && (races + ethnicities).all? { |row| row.is_a?(Hash) }
        end

        # The class (or a fixed label), never the message, the DFN, or the name.
        def failed_read(kind)
          Rails.logger.warn("PatientSerializer: race and ethnicity read failed (#{kind}); sending legacy race")
          nil
        end

        def rows_for(kind)
          data = profile
          return [] unless data

          kind == :race ? data[:races] : data[:ethnicities]
        end

        def described(kind)
          @described ||= {}
          @described[kind] ||= rows_for(kind).map { |row| describe(row, kind) }
        end

        def describe(row, kind)
          code = hl7_code(row)
          slot = category(code, kind)
          {
            name: row[:name],
            slot: slot,
            coding: coding_for(code, kind, slot),
            method_name: collected_method(row)
          }
        end

        def hl7_code(row)
          value = row[:hl7_value]
          value.is_a?(String) ? value.strip : ""
        end

        def collected_method(row)
          value = row[:method_name]
          return unless value.is_a?(String)

          text = value.strip
          text.empty? ? nil : text
        end

        def coded_extension(url, kind)
          items = described(kind)
          {
            url: url,
            extension: code_subs(items, :omb) + code_subs(items, :detailed) + [ text_sub(items) ]
          }
        end

        def code_subs(items, slot)
          url = slot == :omb ? "ombCategory" : "detailed"
          seen = {}
          items.filter_map do |item|
            next unless item[:slot] == slot

            code = item[:coding][:code]
            next if seen[code]

            seen[code] = true
            { url: url, valueCoding: item[:coding] }
          end
        end

        def text_sub(items)
          names = items.filter_map { |item| item[:name].presence if item[:name].is_a?(String) }
          { url: "text", valueString: names.uniq.join(", ") }
        end

        def collection_rows(kind, label)
          described(kind).filter_map do |item|
            next unless item[:method_name]

            { url: COLLECTION_URL, extension: collection_subs(label, item) }
          end
        end

        def collection_subs(label, item)
          [
            { url: "kind", valueCode: label },
            value_extension(item),
            { url: "method", valueString: item[:method_name] }
          ]
        end

        def value_extension(item)
          ext = { url: "value" }
          if item[:coding]
            ext[:valueCoding] = item[:coding]
          else
            ext[:valueString] = item[:name]
          end
          ext
        end

        # :omb, :detailed, or :text. Null flavors are ombCategory on either kind.
        def category(code, kind)
          return :omb if NULL_FLAVORS.include?(code)
          return :text if code.empty? || code == OTHER_RACE || !code.match?(CDC_CODE)
          return :text unless in_hierarchy?(code, kind)
          return :text if ABSTRACT_ROOTS.include?(code)
          return :omb if omb_code?(code, kind)

          :detailed
        end

        def in_hierarchy?(code, kind)
          prefix = code[0, 4].to_i
          return ETHNICITY_PREFIXES.cover?(prefix) if kind == :ethnicity

          RACE_PREFIXES.cover?(prefix) || code == OTHER_PACIFIC_ISLANDER
        end

        def omb_code?(code, kind)
          kind == :ethnicity ? OMB_ETHNICITY_DISPLAYS.key?(code) : OMB_RACE_CODES.include?(code)
        end

        def coding_for(code, kind, slot)
          return if slot == :text

          slot == :omb ? omb_coding(code, kind) : { system: code_system, code: code }
        end

        def omb_coding(code, kind)
          if NULL_FLAVORS.include?(code)
            coding(null_system, code, mapped_display(code, null_system))
          elsif kind == :ethnicity
            coding(code_system, code, OMB_ETHNICITY_DISPLAYS[code])
          else
            coding(code_system, code, mapped_display(code, code_system))
          end
        end

        def coding(system, code, display)
          result = { system: system, code: code }
          result[:display] = display if display
          result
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
