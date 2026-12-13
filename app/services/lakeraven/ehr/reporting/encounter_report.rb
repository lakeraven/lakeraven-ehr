# frozen_string_literal: true

require "csv"

module Lakeraven
  module EHR
    module Reporting
      # Encounter volume and unique-patient counts for a panel over a date
      # range (#335), as summaries, program metrics and a CSV export.
      #
      # Read-only. Encounters come from EncounterGateway.visits, or from the
      # injected encounters_for: callable (DFN -> list of objects answering
      # class_code and period_start). Output is counts only: no DFN appears
      # in a summary, metric, CSV or exception message.
      #
      # A read that raises propagates unchanged, and an answer that is not a
      # list raises SourceUnavailable: a report with a patient missing would
      # show totals that look complete but are not.
      class EncounterReport
        # A read answered, but not with a list. The message names no patient.
        class SourceUnavailable < StandardError; end

        SCOPES = %i[facility system].freeze
        # No demographic source is wired in yet. The breakdown is named as
        # missing rather than reported as 0 or nil, which would read as data.
        NOT_AVAILABLE = "not available"
        # A visit whose service category has no encounter class. Counting it
        # as AMB (Encounter.from_rpms_visit's fallback) would inflate AMB.
        UNCLASSIFIED = "unclassified"
        CSV_HEADER = %w[scope period_start period_end class_code encounters unique_patients].freeze
        ACTIVE_PANEL_LABEL = "Active panel (patients with at least one encounter in the period)"

        # One dated or undated visit, reduced to what the report counts.
        # patient is the DFN string, used only to count distinct patients.
        Visit = Data.define(:patient, :class_code, :date)

        # Arguments are checked here, before any read, so a bad request never
        # touches the source.
        def initialize(patient_dfns:, period:, scope:, encounters_for: nil)
          raise ArgumentError, "scope must be :facility or :system" unless SCOPES.include?(scope)
          raise ArgumentError, "period must be a Range of Date" unless date_range?(period)
          raise ArgumentError, "period must not begin after it ends" if period.begin > period.end
          raise ArgumentError, "patient_dfns must be a list" unless RpmsReadFailure.list?(patient_dfns)
          raise ArgumentError, "encounters_for must respond to call" unless encounters_for.nil? || encounters_for.respond_to?(:call)

          # An Integer DFN and its String are the same patient.
          @patient_dfns = patient_dfns.to_ary.map(&:to_s).uniq.freeze
          @period = period
          @scope = scope.to_s
          @encounters_for = encounters_for
        end

        def quarterly_summary
          groups = dated_visits.group_by { |visit| [ quarter_label(visit.date), visit.class_code ] }
          rows = groups.sort.map do |(quarter, class_code), visits|
            { quarter: quarter, class_code: class_code }.merge(counts(visits))
          end

          header.merge(rows: rows, demographic_bands: NOT_AVAILABLE, undated_encounters: undated_count)
        end

        def utilization_summary
          totals = counts(dated_visits)

          header.merge(
            total_encounters: totals[:encounters],
            unique_patients: totals[:unique_patients],
            by_class: by_class,
            demographic_bands: NOT_AVAILABLE,
            undated_encounters: undated_count
          )
        end

        def program_metrics
          active = { name: "active_panel", label: ACTIVE_PANEL_LABEL, value: counts(dated_visits)[:unique_patients], scope: @scope }
          volumes = by_class.map do |class_code, class_counts|
            {
              name: "encounter_volume", class_code: class_code, label: "Encounter volume: #{class_code}",
              value: class_counts[:encounters], scope: @scope
            }
          end
          bands = { name: "demographic_bands", label: "Demographic bands", value: NOT_AVAILABLE, scope: @scope }

          [ active, *volumes, bands ]
        end

        def to_csv
          prefix = [ @scope, @period.begin.iso8601, @period.end.iso8601 ]
          totals = counts(dated_visits)

          CSV.generate do |csv|
            csv << CSV_HEADER
            by_class.each { |class_code, class_counts| csv << [ *prefix, class_code, class_counts[:encounters], class_counts[:unique_patients] ] }
            csv << [ *prefix, "TOTAL", totals[:encounters], totals[:unique_patients] ]
            csv << [ *prefix, "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ]
          end
        end

        private

        # DateTime is a Date subclass but carries a time; a period is days.
        def date_range?(period)
          period.is_a?(Range) && [ period.begin, period.end ].all? { |bound| bound.instance_of?(Date) }
        end

        def header
          { scope: @scope, period_start: @period.begin, period_end: @period.end }
        end

        # Class code => counts, sorted by class code.
        def by_class
          dated_visits.group_by(&:class_code).sort.to_h { |class_code, visits| [ class_code, counts(visits) ] }
        end

        def counts(visits)
          { encounters: visits.size, unique_patients: visits.map(&:patient).uniq.size }
        end

        def quarter_label(date)
          "#{date.year}-Q#{((date.month - 1) / 3) + 1}"
        end

        # Visits dated inside the period. A visit is placed by its calendar
        # date, so any time on the first or last day counts.
        def dated_visits
          @dated_visits ||= visits.select { |visit| visit.date && @period.cover?(visit.date) }
        end

        # An undated visit cannot be placed in or out of the period, so it is
        # counted apart rather than dropped silently.
        def undated_count
          visits.count { |visit| visit.date.nil? }
        end

        # Every distinct DFN is read once per report. Nothing is memoized
        # until every read has answered, so a failed read fails again on the
        # next call instead of leaving partial totals behind.
        def visits
          @visits ||= @patient_dfns.flat_map { |dfn| read(dfn) }.freeze
        end

        def read(dfn)
          @encounters_for ? read_injected(dfn) : read_gateway(dfn)
        end

        def read_injected(dfn)
          list_of(@encounters_for.call(dfn)).map do |encounter|
            Visit.new(patient: dfn, class_code: encounter.class_code, date: calendar_date(encounter.period_start))
          end
        end

        def read_gateway(dfn)
          list_of(EncounterGateway.visits(dfn)).map do |row|
            encounter = Encounter.from_rpms_visit(row, patient_dfn: dfn)
            class_code = Encounter::VISIT_CLASS.key?(row[:service_category]) ? encounter.class_code : UNCLASSIFIED
            Visit.new(patient: dfn, class_code: class_code, date: calendar_date(encounter.period_start))
          end
        end

        def list_of(answer)
          raise SourceUnavailable, "encounter source did not answer with a list" unless RpmsReadFailure.list?(answer)

          answer.to_ary
        end

        # A Date stays as is; a Time or DateTime gives its own calendar date.
        def calendar_date(value)
          value&.to_date
        end
      end
    end
  end
end
