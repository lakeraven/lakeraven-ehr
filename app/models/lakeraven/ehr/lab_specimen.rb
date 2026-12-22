# frozen_string_literal: true

require "digest"

module Lakeraven
  module EHR
    # One released lab specimen (#1337): when it was collected and released,
    # what it was, its accession, and its results (LabResult). Built by
    # LabGateway.released_results from RpmsRpc::Lab.results.
    #
    # report_text is RPMS's report text for the specimen (comments, the
    # released line, a microbiology report). It is carried, not rendered:
    # the lab page shows only the Observations that came back through the
    # Part 2 egress seam.
    class LabSpecimen
      US_CORE_LAB_PROFILE = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-observation-lab"
      WITHHELD_VALUES = %w[pending canc].freeze
      DATA_ABSENT_UNKNOWN = {
        coding: [ { system: "http://terminology.hl7.org/CodeSystem/data-absent-reason", code: "unknown" } ]
      }.freeze

      attr_reader :collected_at, :released_at, :specimen, :specimen_ien, :accession, :area, :report_text, :results,
                  :position

      def initialize(collected_at:, released_at:, results:, specimen: nil, specimen_ien: nil, accession: nil, area: nil,
                     report_text: [], position: nil)
        @position = position
        @specimen_ien = specimen_ien
        @collected_at = collected_at
        @released_at = released_at
        @specimen = specimen
        @accession = accession
        @area = area
        @report_text = Array(report_text)
        @results = Array(results)
      end

      # One R4 laboratory Observation per result. The ids are derived from
      # the specimen (its position in the gateway's list, area, accession,
      # collected, specimen type) and the result's place in it, so the same
      # read twice has the same ids, and ids are unique within a page by
      # construction: two specimens with no accession collected the same
      # minute (SERUM and URINE) are still at different positions.
      def to_fhir_resources(dfn)
        results.each_with_index.map do |result, index|
          result.to_fhir_observation(
            id: "#{id_prefix}-#{index + 1}", dfn: dfn,
            collected_at: collected_at, released_at: released_at, specimen: specimen
          )
        end
      end

      # The US Core laboratory Observations the FHIR API serves (#1025). Unlike
      # to_fhir_resources, the ids leave out the list position, so a newer
      # specimen in front does not move them (+ordinal+ as for
      # to_fhir_specimen), nor the test's place in the specimen: a test is the
      # nth of its name and LOINC there. A result whose value is only a pending
      # or canc placeholder is no result and is withheld; one with no value
      # says so. A release date with no time (midnight) is no instant: no issued.
      def to_fhir_lab_observations(dfn, ordinal: 0)
        seen = Hash.new(0)
        results.filter_map do |result|
          nth = (seen[[ result.name, result.loinc ]] += 1) - 1
          next if withheld?(result)

          key = [ record_key, ordinal, result.name, result.loinc, nth ].join("|")
          observation = result.to_fhir_observation(
            id: "lab-#{Digest::SHA256.hexdigest(key)[0, 24]}", dfn: dfn,
            collected_at: collected_at, released_at: (released_at unless released_at_midnight?), specimen: specimen
          ).merge(meta: { profile: [ US_CORE_LAB_PROFILE ] })
          result.value.blank? ? observation.merge(dataAbsentReason: DATA_ABSENT_UNKNOWN) : observation
        end
      end

      # Whether to_fhir_lab_observations leaves something of this specimen
      # out: a text-only report (microbiology), or a withheld test.
      def omits_from_fhir?
        results.empty? || results.any? { |result| withheld?(result) }
      end

      # A FHIR Specimen. Its id is the specimen's own key, not its position,
      # so a newer specimen in front does not move it; +ordinal+ tells apart
      # specimens whose keys are identical (the nth among them, in list order).
      # The real RpmsRpc::Lab.results raises when two specimens share a
      # collection instant, so the ordinal is a defensive tiebreak only.
      # RPMS names a specimen and its accession and says nothing else.
      def to_fhir_specimen(dfn, ordinal: 0)
        {
          resourceType: "Specimen",
          id: "spec-#{Digest::SHA256.hexdigest([ record_key, ordinal ].join("|"))[0, 24]}",
          subject: { reference: "Patient/#{dfn}" },
          type: specimen.present? ? { text: specimen } : nil,
          accessionIdentifier: accession.present? ? { value: accession } : nil,
          collection: { collectedDateTime: collected_at.iso8601 }
        }.compact
      end

      # The specimen's identity apart from its place in a list.
      def record_key
        [ area, accession, collected_at&.iso8601, specimen_ien, specimen ].join("|")
      end

      private

      def withheld?(result)
        WITHHELD_VALUES.include?(result.value.to_s.strip.downcase)
      end

      def released_at_midnight?
        !released_at.respond_to?(:hour) || [ released_at.hour, released_at.min, released_at.sec ].all?(&:zero?)
      end

      # A FHIR id is at most 64 of [A-Za-z0-9.-]; an accession has spaces,
      # and carries no meaning the id needs, so it is digested.
      def id_prefix
        key = [ position, area, accession, collected_at&.iso8601, specimen_ien, specimen ].join("|")
        "lab-#{Digest::SHA256.hexdigest(key)[0, 24]}"
      end
    end
  end
end
