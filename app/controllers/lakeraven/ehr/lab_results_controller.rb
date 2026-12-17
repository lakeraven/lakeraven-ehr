# frozen_string_literal: true

module Lakeraven
  module EHR
    # A patient's released lab results (#1337), read only, from RPMS through
    # RpmsRpc::Lab.results (LabGateway.released_results). Only a released
    # specimen is listed; a pending one is not.
    #
    # Same credential as the chart: a SMART token with Observation read, the
    # token's patient compartment, and the session's deliberate patient
    # context. The read is audited against the patient.
    #
    # The patient is the route's dfn read as Patient.canonical_dfn ("01" is
    # patient 1); a dfn that names no patient ("0", "000") answers 404 and
    # RPMS is not asked.
    #
    # The range is the from/to query parameters, each YYYY-MM-DD, by default
    # the last 90 days. A range that is not two such dates, whose from is
    # after its to, whose to is after the site's today, or that spans more
    # than MAX_RANGE_DAYS (RPMS is asked once per specimen) answers 422 and
    # RPMS is not asked.
    #
    # Lab results can carry 42 CFR Part 2 content (a drug screen), so the
    # released results go to filter_fhir_for_egress as laboratory
    # Observations in one searchset Bundle, and the page renders only the
    # Observations that come back. A filter that does not answer a usable
    # Bundle is a 503 with no lab value.
    #
    # Fail closed: a read that failed says so (RpmsReadFailure's fixed text,
    # never the error's message), and a page whose results were all withheld
    # says they could not be shown. Neither says "no released lab results".
    # A page that shows some of the results it sent, but not all, says some
    # could not be shown (never how many, nor why).
    class LabResultsController < WebController
      include BrowserSmartAuthentication
      include ClinicianPatientContext
      include FHIRReadEgress

      rate_limit only: :index

      FHIR_CONTENT_TYPE = "application/fhir+json"
      LAB_RESOURCE = "Observation"
      NOUN = "lab results"
      DEFAULT_DAYS = 90
      MAX_RANGE_DAYS = 730
      ISO_DATE = /\A\d{4}-\d{2}-\d{2}\z/

      # One rendered row: a result read back from a filtered Observation and
      # the day its specimen was collected.
      Row = Struct.new(:collected_on, :specimen, :result, keyword_init: true)

      before_action :authenticate_smart_token!
      before_action :authorize_observation_read!
      before_action :load_patient
      before_action :enforce_token_patient_context!
      before_action :enforce_patient_context!

      def index
        return render_invalid_range unless load_range

        specimens = read_specimens
        return if @failure

        # A released specimen with no results is a report that is text only
        # (microbiology, say). It is not rendered, and the page says so.
        @text_only = specimens.any? { |specimen| specimen.results.empty? }
        resources = specimens.flat_map { |specimen| specimen.to_fhir_resources(@dfn) }
        @rows = []
        return @state = (specimens.empty? ? :none : :text_only) if resources.empty?

        filtered = filter_fhir_for_egress(lab_bundle(resources))
        return refuse_unfiltered_fhir_egress unless usable_bundle?(filtered)

        @rows = lab_rows(filtered, resources.map { |resource| resource[:id] })
        @state = @rows.empty? ? :withheld : :listed
        @partial = @rows.any? && @rows.size < resources.size
      end

      private

      def authorize_observation_read!
        return true if can_read?(LAB_RESOURCE)

        render_forbidden("Insufficient scope to read #{LAB_RESOURCE}")
        false
      end

      # The route's dfn as the patient it names. One that names none is
      # not found, and nothing is read. @route_dfn is the dfn as typed: the
      # session's patient context is bound to it, so links back to this page
      # keep it, while RPMS reads and the audit use the canonical @dfn.
      def load_patient
        @dfn = Patient.canonical_dfn(params[:dfn])
        if @dfn
          @route_dfn = params[:dfn]
          return true
        end

        render plain: "Patient not found", status: :not_found
        false
      end

      # -- The range ------------------------------------------------------------

      # Sets @from and @to, or @range_error naming what was wrong. Both
      # absent is the default range; one alone keeps the other's default.
      def load_range
        today = SiteTime.today
        @from_param = params[:from]
        @to_param = params[:to]
        @from = range_date(@from_param, today - DEFAULT_DAYS, "from")
        @to = range_date(@to_param, today, "to")
        return false if @range_error

        @range_error = range_limit_error(today)
        @range_error.nil?
      end

      def range_limit_error(today)
        if @from > @to
          "The from date (#{@from.iso8601}) must be on or before the to date (#{@to.iso8601})."
        elsif @to > today
          "The to date (#{@to.iso8601}) may not be after today (#{today.iso8601})."
        elsif (@to - @from).to_i > MAX_RANGE_DAYS
          "The range from #{@from.iso8601} to #{@to.iso8601} is more than #{MAX_RANGE_DAYS} days; choose at most #{MAX_RANGE_DAYS} days."
        end
      end

      def range_date(value, default, label)
        return default if value.nil? || value == ""

        date = iso_date(value)
        return date if date

        @range_error ||= "The #{label} date “#{value}” is not a date as year-month-day, for example #{SiteTime.today.iso8601}."
        nil
      end

      def iso_date(value)
        return nil unless value.is_a?(String) && value.match?(ISO_DATE)

        Date.iso8601(value)
      rescue Date::Error
        nil
      end

      def render_invalid_range
        @state = :invalid
        @from = @to = nil
        render :index, status: :unprocessable_entity
      end

      # -- The read -------------------------------------------------------------

      # A failure is classified once and logged by class (never the
      # message, which can carry broker detail and PHI). Errors with their
      # own handlers pass through unchanged.
      def read_specimens
        LabGateway.released_results(@dfn, from: @from, to: @to)
      rescue *RpmsReadFailure::PASS_THROUGH
        raise
      rescue StandardError => error
        @failure = RpmsReadFailure.new(error, noun: NOUN)
        @failure.log(Rails.logger, "[lab_results] #{NOUN} read")
        @state = :failed
        nil
      end

      # -- Egress ---------------------------------------------------------------

      def lab_bundle(resources)
        {
          resourceType: "Bundle",
          type: "searchset",
          total: resources.length,
          entry: resources.map { |resource| { resource: resource } }
        }
      end

      # A Bundle whose entry is a list (possibly empty) of entries that each
      # carry a resource Hash. Anything else is not a page to render.
      def usable_bundle?(document)
        return false unless document.is_a?(Hash) && fhir_value(document, "resourceType") == "Bundle"

        entries = fhir_value(document, "entry")
        entries = [] if entries.nil?
        entries.is_a?(Array) && entries.all? { |entry| fhir_value(entry, "resource").is_a?(Hash) }
      end

      # Only the Observations the filter returned whose id is one this page
      # sent, about this patient, newest collected first (the order sent
      # within a day). An id returned twice is shown once.
      def lab_rows(document, sent_ids)
        observations = Array(fhir_value(document, "entry")).filter_map do |entry|
          resource = fhir_value(entry, "resource")
          resource if lab_observation?(resource, sent_ids)
        end
        rows = observations.uniq { |resource| fhir_value(resource, "id") }.filter_map { |resource| lab_row(resource) }
        rows.each_with_index.sort_by { |row, index| [ -row.collected_on.jd, index ] }.map(&:first)
      end

      def lab_observation?(resource, sent_ids)
        fhir_value(resource, "resourceType") == "Observation" &&
          sent_ids.include?(fhir_value(resource, "id")) &&
          fhir_value(fhir_value(resource, "subject"), "reference") == "Patient/#{@dfn}"
      end

      def lab_row(resource)
        collected_on = observed_on(fhir_value(resource, "effectiveDateTime"))
        result = LabResult.from_fhir_observation(resource)
        return nil if collected_on.nil? || result.name.nil?

        specimen = fhir_value(fhir_value(resource, "specimen"), "display")
        Row.new(collected_on: collected_on, specimen: (specimen if specimen.is_a?(String)), result: result)
      end

      # The collected day as the Observation states it, in its own offset.
      def observed_on(value)
        return nil unless value.is_a?(String)

        value.include?("T") ? Time.iso8601(value).to_date : Date.iso8601(value)
      rescue ArgumentError
        nil
      end

      def fhir_value(object, key)
        return nil unless object.is_a?(Hash)
        return object[key] if object.key?(key)

        object[key.to_sym]
      end

      # -- Audit ----------------------------------------------------------------

      def fhir_resource_type = "Patient"

      def direct_audit_identifier
        Patient.canonical_dfn(route_param(:dfn)) || route_param(:dfn) || super
      end
    end
  end
end
