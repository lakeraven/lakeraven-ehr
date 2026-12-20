# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # US Core RelatedPerson for the emergency contact or next of kin on the
      # RPMS patient record (#1022). RPMS's own rule: no name means nothing on
      # file, so a contact with no name is nil. Elements with nothing on file
      # are left out, never served empty.
      class RelatedPersonContactSerializer
        PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-relatedperson"
        ROLE_SYSTEM = "http://terminology.hl7.org/CodeSystem/v2-0131"
        KINDS = {
          emergency: { record: "emergency-contact", code: "C", display: "Emergency Contact" },
          next_of_kin: { record: "next-of-kin", code: "N", display: "Next-of-Kin" }
        }.freeze

        # The record part of each id, which PatientScopedRead prefixes with the dfn.
        RECORD_IDS = KINDS.values.map { |kind| kind[:record] }.freeze

        def self.call(...) = new(...).to_h

        def initialize(dfn:, kind:, contact:)
          @dfn = dfn
          @kind = KINDS.fetch(kind)
          @contact = contact || {}
        end

        def to_h
          return if value(:name).blank?

          {
            resourceType: "RelatedPerson",
            id: PatientScopedId.build(@dfn, @kind[:record]),
            meta: { profile: [ PROFILE ] },
            active: true,
            patient: { reference: "Patient/#{@dfn}" },
            relationship: relationship,
            name: [ name ],
            telecom: telecom.presence,
            address: address.presence
          }.compact
        end

        private

        def value(key) = @contact[key].to_s.strip

        def relationship
          coding = { system: ROLE_SYSTEM, code: @kind[:code], display: @kind[:display] }
          texts = [ @contact.dig(:relationship, :name), @contact[:other_relationship] ].map { |t| t.to_s.strip }
          [ { coding: [ coding ] } ] + texts.reject(&:empty?).map { |text| { text: text } }
        end

        def name
          family, given = value(:name).split(",", 2).map(&:strip)
          { family: family, given: given.to_s.split.presence, text: value(:name) }.compact
        end

        def telecom
          { home: :phone, work: :phone_work }.filter_map do |use, key|
            { system: "phone", value: value(key), use: use.to_s } if value(key).present?
          end
        end

        def address
          lines = %i[address_line1 address_line2 address_line3].map { |key| value(key) }.reject(&:empty?)
          entry = { line: lines.presence, city: value(:city).presence,
                    state: @contact.dig(:state, :name).to_s.strip.presence, postalCode: value(:zip).presence }.compact
          entry.empty? ? [] : [ entry ]
        end
      end
    end
  end
end
