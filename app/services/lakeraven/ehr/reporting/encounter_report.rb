# frozen_string_literal: true

require "csv"

module Lakeraven
  module EHR
    module Reporting
      # Encounter volume and unique-patient counts for a panel over a date
      # range (#335), as summaries, program metrics and a CSV export.
      #
      # Read-only. Encounters come only from the required encounters_for:
      # callable (DFN String -> list of objects answering class_code,
      # period_start, status and location_ien). There is no default reader:
      # EncounterGateway.visits goes through rpms-rpc's visit read, which
      # answers [] for a failed reply, so a failed read would look like "no
      # visits" and the totals would shrink silently. An RPMS-backed reader
      # comes once rpms-rpc has a visit read that raises on a failed reply.
      #
      # Only finished encounters are counted, and a facility report counts
      # only its location_iens. A counted encounter with no date, or with a
      # class outside Encounter::VALID_CLASS_CODES, is reported apart as
      # undated or unclassified rather than counted or dropped.
      #
      # Output is counts only: no DFN appears in a summary, metric or CSV,
      # and no error this class raises quotes one. An exception the reader
      # raises propagates unchanged, so its message is the reader's, not
      # this class's. An answer that is not a list, or an element that is
      # not a readable encounter, raises SourceUnavailable: a report with a
      # patient missing would show totals that look complete but are not.
      class EncounterReport
        # A read answered, but not with a list of readable encounters. The
        # message names no patient.
        class SourceUnavailable < StandardError; end

        SCOPES = %i[facility system].freeze
        # What a reader element must answer to be counted or excluded.
        ENCOUNTER_FIELDS = %i[class_code period_start status location_ien].freeze
        FINISHED = "finished"
        # A DFN or location IEN given as a String: digits, no leading zero.
        IEN_STRING = /\A[1-9]\d*\z/
        # No demographic source is wired in yet. The breakdown is named as
        # missing rather than reported as 0 or nil, which would read as data.
        NOT_AVAILABLE = "not available"
        CSV_HEADER = %w[scope period_start period_end class_code encounters unique_patients].freeze
        ACTIVE_PANEL_LABEL = "Active panel (patients with at least one encounter in the period)"
        UNDATED_LABEL = "Encounters with no date (not counted)"
        UNCLASSIFIED_LABEL = "Encounters with no recognised class (not counted)"

        # One finished, in-scope visit, reduced to what the report counts.
        # patient is the DFN string, used only to count distinct patients.
        Visit = Data.define(:patient, :class_code, :date) do
          def classified? = Encounter::VALID_CLASS_CODES.include?(class_code)
        end

        # Arguments are checked here, before any read, so a bad request never
        # touches the source. Messages never quote the value refused.
        def initialize(patient_dfns:, period:, scope:, encounters_for:, location_iens: nil)
          raise ArgumentError, "scope must be :facility or :system" unless SCOPES.include?(scope)
          raise ArgumentError, "period must be a Range of Date" unless date_range?(period)
          raise ArgumentError, "period must not begin after it ends" if period.begin > period.end
          raise ArgumentError, "period must include its last day" if period.exclude_end?
          raise ArgumentError, "patient_dfns must be an Array" unless patient_dfns.is_a?(Array)
          raise ArgumentError, "every DFN must be a positive Integer or a String of digits" unless patient_dfns.all? { |dfn| ien?(dfn) }
          raise ArgumentError, "encounters_for must respond to call" unless encounters_for.respond_to?(:call)

          @location_iens = scope_locations(scope, location_iens)
          # An Integer DFN and its String are the same patient.
          @patient_dfns = patient_dfns.map(&:to_s).uniq.freeze
          @period = period
          @scope = scope.to_s
          @encounters_for = encounters_for
        end

        def quarterly_summary
          groups = counted_visits.group_by { |visit| [ quarter_label(visit.date), visit.class_code ] }
          rows = groups.sort.map do |(quarter, class_code), visits|
            { quarter: quarter, class_code: class_code }.merge(counts(visits))
          end

          header.merge(rows: rows, **uncounted)
        end

        def utilization_summary
          totals = counts(counted_visits)

          header.merge(
            total_encounters: totals[:encounters],
            unique_patients: totals[:unique_patients],
            by_class: by_class,
            **uncounted
          )
        end

        def program_metrics
          active = { name: "active_panel", label: ACTIVE_PANEL_LABEL, value: counts(counted_visits)[:unique_patients], scope: @scope }
          volumes = by_class.map do |class_code, class_counts|
            {
              name: "encounter_volume", class_code: class_code, label: "Encounter volume: #{class_code}",
              value: class_counts[:encounters], scope: @scope
            }
          end
          bands = { name: "demographic_bands", label: "Demographic bands", value: NOT_AVAILABLE, scope: @scope }
          undated = { name: "undated_encounters", label: UNDATED_LABEL, value: undated_count, scope: @scope }
          unclassified = { name: "unclassified_encounters", label: UNCLASSIFIED_LABEL, value: unclassified_count, scope: @scope }

          [ active, *volumes, bands, undated, unclassified ]
        end

        def to_csv
          prefix = [ @scope, @period.begin.iso8601, @period.end.iso8601 ]
          totals = counts(counted_visits)

          CSV.generate do |csv|
            csv << CSV_HEADER
            by_class.each { |class_code, class_counts| csv << [ *prefix, class_code, class_counts[:encounters], class_counts[:unique_patients] ] }
            csv << [ *prefix, "TOTAL", totals[:encounters], totals[:unique_patients] ]
            csv << [ *prefix, "demographic_bands", NOT_AVAILABLE, NOT_AVAILABLE ]
            csv << [ *prefix, "undated_encounters", undated_count, NOT_AVAILABLE ]
            csv << [ *prefix, "unclassified_encounters", unclassified_count, NOT_AVAILABLE ]
          end
        end

        private

        # DateTime is a Date subclass but carries a time; a period is days.
        def date_range?(period)
          period.is_a?(Range) && [ period.begin, period.end ].all? { |bound| bound.instance_of?(Date) }
        end

        def ien?(value)
          (value.is_a?(Integer) && value.positive?) || (value.is_a?(String) && IEN_STRING.match?(value))
        end

        # A facility report names its locations; a system report counts all
        # of them and is given none, so the two cannot be confused.
        def scope_locations(scope, location_iens)
          if scope == :system
            raise ArgumentError, "a system report must not be given location_iens" unless location_iens.nil?

            return nil
          end

          unless location_iens.is_a?(Array) && location_iens.any? && location_iens.all? { |ien| ien?(ien) }
            raise ArgumentError, "a facility report needs location_iens: positive Integers or Strings of digits"
          end

          location_iens.map(&:to_i).uniq.freeze
        end

        def header
          { scope: @scope, period_start: @period.begin, period_end: @period.end }
        end

        def uncounted
          {
            demographic_bands: NOT_AVAILABLE,
            undated_encounters: undated_count,
            unclassified_encounters: unclassified_count
          }
        end

        # Class code => counts, sorted by class code.
        def by_class
          counted_visits.group_by(&:class_code).sort.to_h { |class_code, visits| [ class_code, counts(visits) ] }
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

        def counted_visits
          @counted_visits ||= dated_visits.select(&:classified?)
        end

        # A visit whose class is not recognised would inflate whichever class
        # it was guessed as, so it is counted apart, never as a class.
        def unclassified_count
          dated_visits.count { |visit| !visit.classified? }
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

        # Every element is checked, counted or not, before any is kept.
        def read(dfn)
          encounters = list_of(@encounters_for.call(dfn))
          raise SourceUnavailable, "encounter source answered an element that is not an encounter" unless encounters.all? { |encounter| encounter?(encounter) }

          encounters.select { |encounter| counted?(encounter) }.map do |encounter|
            Visit.new(patient: dfn, class_code: encounter.class_code, date: calendar_date(encounter.period_start))
          end
        end

        def list_of(answer)
          raise SourceUnavailable, "encounter source did not answer with a list" unless RpmsReadFailure.list?(answer)

          answer.to_ary
        end

        def encounter?(encounter)
          ENCOUNTER_FIELDS.all? { |field| encounter.respond_to?(field) }
        end

        # Finished and, for a facility report, at one of its locations. Any
        # other status is not utilization and is left out silently.
        def counted?(encounter)
          encounter.status == FINISHED && (@location_iens.nil? || @location_iens.include?(encounter.location_ien.to_i))
        end

        # The reader supplies RPMS wall-clock times, so the calendar date is
        # the date the value shows, not its UTC date.
        def calendar_date(value)
          value&.to_date
        end
      end
    end
  end
end
