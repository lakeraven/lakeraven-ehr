# frozen_string_literal: true

module Lakeraven
  module EHR
    # The chart's "Chief complaints by visit" section (#1301): the newest
    # visits, each with the chief complaint text read back through
    # ChiefComplaintGateway.for_visit. Read only.
    #
    # A failed read is never "none recorded": a visits read that fails gives
    # the section a message, and a visit whose read fails is marked
    # unreadable. Only the exception class is logged (the message can carry
    # PHI). Errors with their own handlers (RpmsReadFailure::PASS_THROUGH)
    # propagate so the chart keeps its existing handling.
    class ChartVisitChiefComplaints
      MAX_VISITS = 10
      WITHHELD = "Visits are not included for this access."
      VISITS_UNREADABLE = "Visits could not be read."
      NO_VISITS = "No visits recorded."

      Row = Struct.new(:visit_ien, :datetime, :location, :texts, :state, keyword_init: true)

      attr_reader :message, :rows

      # Nil when the backend does not provide pcc_screens: no section at all.
      def self.for_chart(dfn, readable:)
        return unless BackendRegistry.current.provides?(:pcc_screens)

        new(dfn, readable: readable).tap(&:load)
      end

      def initialize(dfn, readable:)
        @dfn = dfn.to_s
        @readable = readable
        @rows = []
      end

      def load
        return @message = WITHHELD unless @readable

        visits = read_visits
        return @message = VISITS_UNREADABLE unless visits
        return @message = NO_VISITS if visits.empty?

        @rows = visits.map { |visit| row_for(visit) }
      end

      private

      def read_visits
        list = EncounterGateway.visits(@dfn)
        return log_failure("visits", list.class) unless list.is_a?(Array)

        usable = list.select { |v| v.is_a?(Hash) && v[:visit_ien].is_a?(Integer) && v[:visit_ien].positive? }
        return log_failure("visits", "no usable rows") if usable.empty? && !list.empty?

        usable.uniq { |v| v[:visit_ien] }.first(MAX_VISITS)
      rescue *RpmsReadFailure::PASS_THROUGH
        raise
      rescue StandardError => error
        log_failure("visits", error.class)
      end

      def row_for(visit)
        texts = complaint_texts(visit[:visit_ien])
        Row.new(visit_ien: visit[:visit_ien], datetime: visit[:datetime], location: visit[:location],
                texts: texts || [], state: texts.nil? ? :unreadable : (texts.empty? ? :none : :recorded))
      end

      # The texts, or nil when the read failed or answered something else.
      def complaint_texts(visit_ien)
        entries = ChiefComplaintGateway.for_visit(visit_ien)
        usable = entries.is_a?(Array) && entries.all? { |e| e.is_a?(Hash) && e[:text].is_a?(String) && !e[:text].strip.empty? }
        return log_failure("chief complaint", entries.class) unless usable

        entries.map { |e| e[:text] }
      rescue *RpmsReadFailure::PASS_THROUGH
        raise
      rescue StandardError => error
        log_failure("chief complaint", error.class)
      end

      # Logs the class only; answers nil.
      def log_failure(what, klass)
        Rails.logger.error("[chart] #{what} read failed: #{klass}")
        nil
      end
    end
  end
end
