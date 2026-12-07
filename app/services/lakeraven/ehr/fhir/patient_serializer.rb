# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # Serializes a Patient model to a US Core conformant FHIR R4 Patient hash.
      class PatientSerializer
        US_CORE_PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-patient"
        US_CORE_TRIBAL_AFFILIATION_URL = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-tribal-affiliation"
        IHS_TRIBE_SYSTEM = "https://terminology.lakeraven.com/CodeSystem/ihs-tribe"

        # CDC Race & Ethnicity code system OID
        RACE_CODE_SYSTEM = "urn:oid:2.16.840.1.113883.6.238"

        # HL7 v3 NullFlavor code system, for race that is unknown or declined
        NULL_FLAVOR_SYSTEM = "http://terminology.hl7.org/CodeSystem/v3-NullFlavor"

        # Map RPMS race values to US Core ombCategory codings: the five OMB race
        # codes, or UNK / ASKU. Values not in this map (e.g. OTHER) are sent as
        # text only. :text overrides the display as the race text when given.
        RACE_CODE_MAP = {
          "AMERICAN INDIAN OR ALASKA NATIVE" => { system: RACE_CODE_SYSTEM, code: "1002-5", display: "American Indian or Alaska Native" },
          "AMERICAN INDIAN" => { system: RACE_CODE_SYSTEM, code: "1002-5", display: "American Indian or Alaska Native" },
          "ALASKA NATIVE" => { system: RACE_CODE_SYSTEM, code: "1002-5", display: "American Indian or Alaska Native" },
          "ASIAN" => { system: RACE_CODE_SYSTEM, code: "2028-9", display: "Asian" },
          "BLACK OR AFRICAN AMERICAN" => { system: RACE_CODE_SYSTEM, code: "2054-5", display: "Black or African American" },
          "BLACK" => { system: RACE_CODE_SYSTEM, code: "2054-5", display: "Black or African American" },
          "NATIVE HAWAIIAN OR OTHER PACIFIC ISLANDER" => { system: RACE_CODE_SYSTEM, code: "2076-8", display: "Native Hawaiian or Other Pacific Islander" },
          "WHITE" => { system: RACE_CODE_SYSTEM, code: "2106-3", display: "White" },
          "UNKNOWN" => { system: NULL_FLAVOR_SYSTEM, code: "UNK", display: "unknown", text: "Unknown" },
          "DECLINED TO ANSWER" => { system: NULL_FLAVOR_SYSTEM, code: "ASKU", display: "asked but unknown", text: "Declined to answer" }
        }.freeze

        # Tribal affiliation is opt-in and off by default: no app caller opts
        # in until the egress authorization gate exists (#566).
        def self.call(patient, tribal_affiliation: false)
          new(patient, tribal_affiliation: tribal_affiliation).to_h
        end

        def initialize(patient, tribal_affiliation: false)
          @p = patient
          @tribal_affiliation = tribal_affiliation == true
        end

        def to_h
          resource = {
            resourceType: "Patient",
            id: @p.dfn.to_s,
            meta: { profile: [ US_CORE_PROFILE ] },
            name: [ build_name ],
            gender: gender_value
          }
          resource[:birthDate] = @p.dob.iso8601 if @p.dob

          ids = build_identifiers
          resource[:identifier] = ids if ids.any?

          addrs = build_addresses
          resource[:address] = addrs if addrs.any?

          telecoms = build_telecoms
          resource[:telecom] = telecoms if telecoms.any?

          exts = build_extensions
          resource[:extension] = exts if exts.any?

          resource
        end

        private

        def build_name
          return {} if @p.name.blank?

          parts = @p.name.split(",")
          family = parts[0]&.strip
          given = parts[1]&.strip&.split(" ") || []
          { use: "official", family: family, given: given }
        end

        def gender_value
          case @p.sex
          when "M" then "male"
          when "F" then "female"
          else "unknown"
          end
        end

        def build_identifiers
          ids = []
          ids << { use: "usual", system: "urn:oid:2.16.840.1.113883.4.349", value: @p.dfn.to_s } if @p.dfn.present?
          ids << { use: "secondary", system: "http://hl7.org/fhir/sid/us-ssn", value: @p.ssn } if @p.ssn.present?
          ids
        end

        def build_addresses
          return [] if @p.address_line1.blank?

          [ { use: "home", line: [ @p.address_line1 ], city: @p.city,
             state: @p.state, postalCode: @p.zip_code, country: "US" }.compact ]
        end

        def build_telecoms
          return [] if @p.phone.blank?

          [ { system: "phone", value: @p.phone, use: "home" } ]
        end

        def build_extensions
          exts = []

          # US Core Race extension (complex extension per US Core spec)
          exts << build_race_extension if @p.race.present?

          # US Core Ethnicity extension (Inferno requires this)
          exts << build_ethnicity_extension

          # US Core tribal affiliation (#1187), only on explicit opt-in; without
          # it no tribal read is made. Never the enrollment number.
          if @tribal_affiliation
            tribe = @p.fhir_tribal_affiliation
            exts << build_tribal_affiliation_extension(tribe) if tribe.present?
          end

          # SOGI extensions (USCDI v3 / ONC 170.315(a)(15))
          if @p.respond_to?(:sexual_orientation) && @p.sexual_orientation.present?
            exts << {
              url: "http://hl7.org/fhir/StructureDefinition/patient-sexualOrientation",
              valueString: @p.sexual_orientation
            }
          end

          if @p.respond_to?(:gender_identity) && @p.gender_identity.present?
            exts << {
              url: "http://hl7.org/fhir/StructureDefinition/patient-genderIdentity",
              valueString: @p.gender_identity
            }
          end

          exts
        end

        # tribalAffiliation is a CodeableConcept (IHS tribe code when known,
        # tribe name as text); isEnrolled is sent only when RPMS holds an
        # enrollment, never as false.
        def build_tribal_affiliation_extension(tribe)
          concept = {}
          concept[:coding] = [ { system: IHS_TRIBE_SYSTEM, code: tribe[:code] } ] if tribe[:code].present?
          concept[:text] = tribe[:name]

          sub_extensions = [ { url: "tribalAffiliation", valueCodeableConcept: concept } ]
          sub_extensions << { url: "isEnrolled", valueBoolean: true } if tribe[:enrolled] == true

          { url: US_CORE_TRIBAL_AFFILIATION_URL, extension: sub_extensions }
        end

        def build_race_extension
          race_upper = @p.race.upcase.strip
          mapped = RACE_CODE_MAP[race_upper]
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

          {
            url: "http://hl7.org/fhir/us/core/StructureDefinition/us-core-race",
            extension: sub_extensions
          }
        end

        def build_ethnicity_extension
          {
            url: "http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity",
            extension: [
              { url: "text", valueString: "Unknown" }
            ]
          }
        end
      end
    end
  end
end
