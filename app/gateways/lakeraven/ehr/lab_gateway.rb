# frozen_string_literal: true

require "rpms_rpc/api/lab"

module Lakeraven
  module EHR
    # A patient's released lab results (#1337), from RpmsRpc::Lab.results
    # (ORWLRR INTERIMG stepped older, one specimen per call, the Labs tab's
    # Most Recent view).
    #
    # Only a released specimen is a result the chart shows: status :final
    # with a released date. A pending specimen is left out. A broker error
    # propagates, and an answer that is not a list raises: neither is "no
    # results". A dfn that is not a positive canonical id ("01", "0", "")
    # raises ArgumentError before RPMS is asked: RpmsRpc::Lab.results would
    # answer [] for it, which would read as "no results".
    #
    # The real read is audited per RPC: it runs on RpcSupport.broker, the
    # BackendRegistry's client (for rpms, the request's per-user connection
    # when RpmsSessions.with_user scoped one, else the configured client)
    # wrapped in AuditedBroker, so each RPC it executes leaves a
    # RemoteProcedure audit row. It fails closed:
    # an RPC that cannot be recorded raises AuditedBroker::UnrecordedAccessError
    # and its answer is not returned.
    class LabGateway
      # Raised when RpmsRpc::Lab.results answers something other than a list.
      # The message names the class that came back, never its content.
      class UnexpectedAnswer < StandardError; end

      # LabSpecimens collected from +from+ through +to+ and released, newest
      # collected first. Each knows its position in that list, so the ids of
      # its Observations are unique within the page.
      #
      # +via+ is a provider answering +results+ (a test's fake); without one
      # the read runs on RpmsRpc::Lab through an audited client.
      #
      # +on_unreleased+, when given, is called (with no arguments, never the
      # row) once if any row was left out as not released.
      def self.released_results(dfn, from:, to: Date.today, via: nil, on_unreleased: nil)
        dfn = dfn.to_s
        raise ArgumentError, "Lab results need a patient's canonical dfn" unless Patient.canonical_dfn(dfn) == dfn

        answer = via ? via.results(dfn, from: from, to: to) : audited_results(dfn, from: from, to: to)
        raise UnexpectedAnswer, "Lab results returned #{answer.class}, not a list" unless answer.is_a?(Array)

        released = answer.select { |row| released?(row) }
        on_unreleased&.call if released.size < answer.size
        released.each_with_index
              .sort_by { |row, index| [ -instant(row[:collected_at]).to_r, index ] }
              .each_with_index
              .map { |(row, _), position| specimen(row, position) }
      end

      def self.released?(row)
        row.is_a?(Hash) && row[:status] == :final && row[:released_at].present?
      end
      private_class_method :released?

      def self.specimen(row, position)
        LabSpecimen.new(
          position: position,
          specimen_ien: row[:specimen_ien],
          collected_at: row[:collected_at],
          released_at: row[:released_at],
          specimen: row[:specimen],
          accession: row[:accession],
          area: row[:area],
          report_text: row[:text],
          results: Array(row[:tests]).map { |test| result(test) }
        )
      end
      private_class_method :specimen

      def self.result(test)
        LabResult.new(
          name: test[:name], value: test[:value], units: test[:units],
          reference_range: test[:range], flag: test[:flag], loinc: test[:loinc]
        )
      end
      private_class_method :result

      # A Date collected_at (no time recorded) orders as the start of its day.
      # RPMS always gives one (RpmsRpc::Lab.results raises otherwise).
      def self.instant(value)
        value.to_time
      end
      private_class_method :instant

      # RpmsRpc::Lab.results scoped to RpcSupport.broker: the BackendRegistry
      # client wrapped in AuditedBroker (idempotent, so a client already
      # wrapped is not wrapped twice). Gateways never reach the rpms-rpc
      # client directly (#646).
      def self.audited_results(dfn, from:, to:)
        ::RpmsRpc.with_client(RpcSupport.broker) do
          ::RpmsRpc::Lab.results(dfn, from: from, to: to)
        end
      end
      private_class_method :audited_results
    end
  end
end
