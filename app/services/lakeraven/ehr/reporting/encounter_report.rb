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
      # Every element of an answer is checked before any is kept: its status
      # must be one of Encounter::VALID_STATUSES exactly, its period_start nil
      # or a Date or time (Strings and numbers are never parsed), and its
      # location_ien nil or a positive IEN. Anything else raises
      # SourceUnavailable rather than being guessed at or dropped.
      #
      # Only finished encounters are counted, and a facility report counts
      # only its location_iens. A finished encounter that a facility report
      # cannot place because it has no location, no date, or a class outside
      # Encounter::VALID_CLASS_CODES is reported apart as unlocated, undated
      # or unclassified (in that order of precedence), never counted or
      # dropped. A system report counts visits with no location normally.
      #
      # The unclassified guard sees only the class the reader gives. A future
      # RPMS reader must not pass rows through Encounter.from_rpms_visit
      # unchanged: it maps every unmapped service category to AMB, so an
      # unknown category would be counted as ambulatory, not as unclassified.
      # Likewise, a reader that builds Lakeraven::EHR::Encounter models must
      # hand the model real Times and Integer IENs, never raw FileMan
      # strings: the model casts period_start and location_ien before this
      # class sees them, so a raw string can become a far-future time or nil
      # and pass the checks below as a plausible value.
      #
      # Each element's four fields are read exactly once, into a snapshot
      # that is checked and then counted, so an element that answers
      # differently on a later read is judged by its first answer.
      #
      # Output is counts only: no DFN appears in a summary, metric, CSV,
      # inspect, as_json, to_json or to_yaml, and no error this class raises
      # quotes one. The caller's DFN Strings are copied, so changing one after
      # construction changes nothing here, and the reader gets frozen copies. An exception the
      # reader raises propagates unchanged, so its message is the reader's,
      # not this class's. An answer that is not a list, or an element that is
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
        # What a reader element's period_start may be, besides nil.
        PERIOD_START_TYPES = [ Date, DateTime, Time, ActiveSupport::TimeWithZone ].freeze
        # No demographic source is wired in yet. The breakdown is named as
        # missing rather than reported as 0 or nil, which would read as data.
        NOT_AVAILABLE = "not available"
        CSV_HEADER = %w[scope period_start period_end class_code encounters unique_patients].freeze
        ACTIVE_PANEL_LABEL = "Active panel (patients with at least one encounter in the period)"
        UNDATED_LABEL = "Encounters with no date (not counted)"
        UNCLASSIFIED_LABEL = "Encounters with no recognised class (not counted)"
        UNLOCATED_LABEL = "Encounters with no location (not counted)"

        # One finished, in-scope visit, reduced to what the report counts.
        # patient is the DFN string, used only to count distinct patients.
        # located is false only for a facility report's visit with no location.
        Visit = Data.define(:patient, :class_code, :date, :located) do
          def classified? = Encounter::VALID_CLASS_CODES.include?(class_code)
          def located? = located
          def in?(period) = !date.nil? && period.cover?(date)
        end

        # A reader element's fields as answered by their one read.
        Snapshot = Data.define(*ENCOUNTER_FIELDS)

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
          # An Integer DFN and its String are the same patient. Each is a
          # frozen copy, so neither the caller nor the reader can change it.
          @patient_dfns = patient_dfns.map { |dfn| dfn.to_s.dup.freeze }.uniq.freeze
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
          unlocated = { name: "unlocated_encounters", label: UNLOCATED_LABEL, value: unlocated_count, scope: @scope }

          [ active, *volumes, bands, undated, unclassified, unlocated ]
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
            csv << [ *prefix, "unlocated_encounters", unlocated_count, NOT_AVAILABLE ]
          end
        end

        # Names the report but no patient: the DFNs and visits it holds are
        # left out, so a log line or console echo carries no identifier.
        def inspect
          "#<#{self.class.name} scope=#{@scope} period=#{@period.begin.iso8601}..#{@period.end.iso8601}>"
        end
        alias to_s inspect

        # Serialised, the report is only its scope and period, so a report
        # handed to a logger, job argument or JSON response carries no DFN or
        # visit. Options are accepted and ignored.
        def as_json(*)
          { "scope" => @scope, "period_start" => @period.begin.iso8601, "period_end" => @period.end.iso8601 }
        end

        def to_json(*args)
          as_json.to_json(*args)
        end

        # Psych calls this for to_yaml, in place of dumping every ivar.
        def encode_with(coder)
          as_json.each { |key, value| coder[key] = value }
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
            unclassified_encounters: unclassified_count,
            unlocated_encounters: unlocated_count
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

        # Located visits dated inside the period. A visit is placed by its
        # calendar date, so any time on the first or last day counts.
        def dated_visits
          @dated_visits ||= located_visits.select { |visit| visit.in?(@period) }
        end

        def located_visits
          @located_visits ||= visits.select(&:located?)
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
          located_visits.count { |visit| visit.date.nil? }
        end

        # A facility report cannot tell whether a visit with no location was
        # its own, so one in the period or undated is counted apart. A system
        # report marks every visit located, so this is 0 there.
        def unlocated_count
          visits.count { |visit| !visit.located? && (visit.date.nil? || visit.in?(@period)) }
        end

        # Every distinct DFN is read once per report. Nothing is memoized
        # until every read has answered, so a failed read fails again on the
        # next call instead of leaving partial totals behind.
        def visits
          @visits ||= @patient_dfns.flat_map { |dfn| read(dfn) }.freeze
        end

        # Every element is read once and checked, counted or not, before any
        # is kept.
        def read(dfn)
          encounters = list_of(@encounters_for.call(dfn)).map { |element| snapshot(element) }
          encounters.each { |encounter| check_element(encounter) }

          encounters.select { |encounter| counted?(encounter) }.map do |encounter|
            Visit.new(patient: dfn, class_code: encounter.class_code, date: calendar_date(encounter.period_start),
                      located: @location_iens.nil? || !encounter.location_ien.nil?)
          end
        end

        def list_of(answer)
          raise SourceUnavailable, "encounter source did not answer with a list" unless RpmsReadFailure.list?(answer)

          list = answer.to_ary
          raise SourceUnavailable, "encounter source did not answer with a list" unless list.is_a?(Array)

          list
        end

        # Reads each field of the element exactly once.
        def snapshot(element)
          unless ENCOUNTER_FIELDS.all? { |field| element.respond_to?(field) }
            raise SourceUnavailable, "encounter source answered an element that is not an encounter"
          end

          Snapshot.new(**ENCOUNTER_FIELDS.to_h { |field| [ field, element.public_send(field) ] })
        end

        # Raises unless the snapshot holds a value the report can read in
        # every field. The messages name the field, never the value.
        def check_element(encounter)
          raise SourceUnavailable, "encounter source answered an unreadable status" unless status?(encounter.status)
          raise SourceUnavailable, "encounter source answered an unreadable period_start" unless period_start?(encounter.period_start)
          raise SourceUnavailable, "encounter source answered an unreadable location_ien" unless location?(encounter.location_ien)
        end

        def status?(value)
          value.is_a?(String) && Encounter::VALID_STATUSES.include?(value)
        end

        def period_start?(value)
          value.nil? || PERIOD_START_TYPES.any? { |type| value.is_a?(type) }
        end

        def location?(value)
          value.nil? || ien?(value)
        end

        # Finished and, for a facility report, at one of its locations or at
        # none (counted as unlocated). Any other valid status is not
        # utilization and is left out silently.
        def counted?(encounter)
          return false unless encounter.status == FINISHED
          return true if @location_iens.nil? || encounter.location_ien.nil?

          @location_iens.include?(encounter.location_ien.to_i)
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
