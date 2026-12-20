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

      private

      # A FHIR id is at most 64 of [A-Za-z0-9.-]; an accession has spaces,
      # and carries no meaning the id needs, so it is digested.
      def id_prefix
        key = [ position, area, accession, collected_at&.iso8601, specimen_ien, specimen ].join("|")
        "lab-#{Digest::SHA256.hexdigest(key)[0, 24]}"
      end
    end
  end
end
