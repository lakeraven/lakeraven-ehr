# frozen_string_literal: true

module Lakeraven
  module EHR
    class PatientsController < ApplicationController
      disclosure_surface :fhir_api
      include PatientCompartment

      rate_limit only: %i[index show]

      before_action :enforce_patient_context!, only: :show
      before_action :enforce_patient_search_context!, only: :index
      before_action :refuse_undeclared_search_parameters!, :validate_patient_search_values!, only: :index

      def index
        matches = resolve_patient_search
        # Same as render_bundle / fhir_search_bundle: total is the length of
        # the whole match set, not of this page. _revinclude rows are appended
        # after the page and are not counted.
        total = matches.length
        # A sort reads FHIR elements, so a sorted search orders every match
        # before paging; an unsorted one serializes only the page. Sort keys
        # come from a serialization that does not read race or ethnicity
        # (name, gender, birthDate, and id do not depend on it). The page
        # is serialized afterwards, and that serialization does the read.
        page = if fhir_sort_keys.any?
          fhir_page(patients_in_sort_order(matches)).map(&:to_fhir)
        else
          fhir_page(matches).map(&:to_fhir)
        end

        entries = page.map { |resource| { resource: resource, search: { mode: "match" } } }

        # _revinclude hands the caller resources of ANOTHER type, so it needs
        # that type's read scope like any other read. A `user/Patient.read`
        # token used to receive Provenance entries — including their agent
        # references — because the inclusion was never authorized.
        if params[:_revinclude] == "Provenance:target" && readable_included_types(%w[Provenance]).any?
          page.each do |resource|
            ProvenanceStore.instance.for_target("Patient", "rpms-#{resource[:id]}").each do |prov|
              entries << { resource: prov.to_fhir, search: { mode: "include" } }
            end
          end
        end

        render_fhir_egress(paged_search_bundle(entries, total: total))
      end

      def show
        patient = Patient.find_by_dfn(params[:dfn])

        if patient.nil?
          render_operation_outcome(
            status: :not_found,
            severity: "error",
            code: "not-found",
            diagnostics: "Patient not found"
          )
          return
        end

        render_fhir_egress(patient.to_fhir)
      end

      private

      def enforce_patient_context!
        authorize_patient_context!(params[:dfn])
      end

      # A patient-bound token may search only within its own compartment. An
      # unqualified search (by name, by SSN, or with no parameter at all) is a
      # cross-patient read, so a bound token cannot issue one: it must name
      # its own DFN in `_id`. Unbound (user/ or system/) tokens are unaffected.
      def enforce_patient_search_context!
        authorize_patient_search!(params[:_id])
      end

      # Every parameter given narrows the match set: FHIR search parameters
      # combine with AND. birthdate and gender used to apply only alongside
      # name, and _id discarded every other parameter, so `?birthdate=` alone
      # or `?_id=1&gender=male` returned patients the search had excluded.
      # Each parameter here is declared in FHIR::SearchCapabilities. A
      # parameter applies when its key is in the query string: the before
      # actions have refused it there if its value is blank, so nothing they
      # passed as given is then read here as absent.
      def resolve_patient_search
        results = if raw_query.key?("_id")
          # find_by_dfn reads "01" or "1abc" as 1, so the patient is kept only
          # when the id it serves (its DFN, as PatientSerializer writes it) is
          # the value sent.
          patient = Patient.find_by_dfn(params[:_id])
          patient && patient.dfn.to_s == params[:_id] ? [ patient ] : []
        elsif params.key?(:identifier)
          identifier_candidates(*patient_identifier)
        else
          Patient.search(params[:name].to_s)
        end
        results = filter_by_identifier(results, *patient_identifier) if params.key?(:identifier)
        results = filter_by_name(results) if raw_query.key?("name") && (raw_query.key?("_id") || raw_query.key?("identifier"))
        if params.key?(:birthdate)
          results = results.select { |patient| date_searches_match?(fhir_without_race_ethnicity(patient)) }
        end
        results = filter_by_gender(results) if params.key?(:gender)
        results
      end

      # The patients the name lookup itself would return, among these.
      def filter_by_name(patients)
        named = Patient.search(params[:name]).map { |p| p.dfn.to_s }
        patients.select { |p| named.include?(p.dfn.to_s) }
      end

      # The identifier systems PatientSerializer#build_identifiers serves.
      DFN_SYSTEM = "urn:oid:2.16.840.1.113883.4.349"
      SSN_SYSTEM = "http://hl7.org/fhir/sid/us-ssn"
      IDENTIFIER_SYSTEMS = [ DFN_SYSTEM, SSN_SYSTEM ].freeze

      # [system, value]: system is nil for a bare value and "" for `|value`.
      # validate_patient_identifier! has already refused every other shape.
      def patient_identifier
        value = params[:identifier]
        value.include?("|") ? value.split("|", 2) : [ nil, value ]
      end

      # Who the backend lookups name for this identifier. `|value` asks for
      # an identifier with no system, and every served identifier has one.
      # The SSN index answers with a thin row (the SSN without punctuation,
      # no date of birth), so each SSN hit is re-read by its DFN and only a
      # patient that re-reads is kept: every later filter sees the full
      # patient. The SSN lookup is asked only for a value that is an SSN.
      def identifier_candidates(system, value)
        return [] if system == ""

        by_dfn = Patient.find_by_dfn(value) if system.nil? || system == DFN_SYSTEM
        ssn = ssn_digits(value) if system.nil? || system == SSN_SYSTEM
        by_ssn = ssn ? Patient.search_by_ssn(ssn).filter_map { |row| Patient.find_by_dfn(row.dfn) } : []
        ([ by_dfn ] + by_ssn).compact.uniq { |patient| patient.dfn.to_s }
      end

      # Compared as served: the backend lookups are looser than the
      # identifier (find_by_dfn reads "01" as 1, and the SSN index ignores
      # punctuation), so a patient matches only when its own resource carries
      # this system and value. The DFN compares as an exact string. The SSN
      # compares as 9 digits with dashes ignored: RPMS may store it dashed or
      # not, and a value with any other character, or not 9 digits, never
      # matches it. A bare value matches either identifier by its own rule. A
      # loose backend hit never widens the match, and `_id` with an
      # identifier must satisfy both.
      def filter_by_identifier(patients, system, value)
        patients.select do |patient|
          Array(fhir_without_race_ethnicity(patient)[:identifier]).any? do |served|
            (system.nil? || served[:system] == system) && served_identifier_matches?(served, value)
          end
        end
      end

      def served_identifier_matches?(served, value)
        case served[:system]
        when DFN_SYSTEM then served[:value] == value
        when SSN_SYSTEM
          ssn = ssn_digits(value)
          !ssn.nil? && ssn == ssn_digits(served[:value])
        else false
        end
      end

      # The 9 digits of an SSN written with or without dashes, or nil when the
      # value is anything else.
      def ssn_digits(value)
        digits = value.to_s.delete("-")
        digits if digits.match?(/\A\d{9}\z/)
      end

      # Compared as served: PatientSerializer is what turns RPMS sex into a
      # FHIR gender, so a patient matches the gender its own resource shows.
      # Gender and birthDate do not depend on race or ethnicity, so this
      # comparison and the birthdate predicate serialize without reading them.
      def filter_by_gender(patients)
        patients.select { |patient| fhir_without_race_ethnicity(patient)[:gender] == params[:gender] }
      end

      # fhir_sort's stable order, applied to resources that do not read race
      # or ethnicity, mapped back onto these patients.
      def patients_in_sort_order(patients)
        resources = patients.map { |patient| fhir_without_race_ethnicity(patient) }
        by_resource = resources.zip(patients).to_h { |resource, patient| [ resource.object_id, patient ] }
        fhir_sort(resources).map { |resource| by_resource.fetch(resource.object_id) }
      end

      def fhir_without_race_ethnicity(patient)
        patient.to_fhir(race_ethnicity: false)
      end

      GENDERS = %w[male female other unknown].freeze
      SINGLE_VALUED = %w[_id name gender].freeze

      # The result and format parameters every search honours
      # (FHIRSearchBundle, or the format negotiation for _format).
      RESULT_PARAMETERS = %w[_count _offset _sort _include _revinclude _elements _format].freeze

      # A parameter this search does not apply is refused, not ignored: a
      # client that sent `family=` or `name:exact=` would read every patient
      # as matching it. A modifier is refused too, since the parameter it
      # names is applied without it. Path parameters Rails adds are not in
      # the query string, so they are not read here. Nor is a request body: a
      # search that carries body parameters (form or JSON) is refused before
      # anything else is read, so the search only ever reads the query string.
      # A parameter whose name is percent-encoded (`gen%64er=`) is refused, so
      # every applied key is spelled as sent and is one the log filter
      # recognises; values stay free to be encoded. A Patient parameter given
      # as a bare key (`birthdate`, no `=`) has no value to apply, so it is
      # refused rather than read as absent. Empty segments (`?&name=DOE`) are
      # dropped before these checks.
      def refuse_undeclared_search_parameters!
        body = begin
          request.request_parameters
        rescue ActionDispatch::Http::Parameters::ParseError, ActionController::BadRequest
          { "unparsable body" => nil }
        end
        return refuse_unsupported("request body", body.keys.join(", "), [ "parameters in the query string" ]) if body.any?

        parts = request.query_string.split("&").reject(&:empty?)
        encoded = parts.map { |part| part.split("=", 2).first }.find { |name| name.include?("%") }
        return refuse_encoded_parameter_name(encoded) if encoded

        patient_parameters = FHIR::SearchCapabilities.search_params_for("Patient").keys
        declared = patient_parameters + RESULT_PARAMETERS
        undeclared = raw_query.keys.find { |key| declared.exclude?(key) }
        return refuse_unsupported(undeclared, Array(raw_query[undeclared]).first.to_s, declared) if undeclared

        bare = parts.reject { |part| part.include?("=") }.find { |name| patient_parameters.include?(name) }
        refuse_search_parameter(bare, "given with a value") if bare
      end

      def refuse_encoded_parameter_name(name)
        render_operation_outcome(
          status: :bad_request,
          severity: "error",
          code: "invalid",
          diagnostics: "Search parameter name #{name.inspect} must not be percent-encoded"
        )
      end

      # A value this filter cannot apply is refused, not skipped: skipping it
      # answers a search the client did not send. birthdate is a date parameter
      # (FHIRSearchBundle), refused there. _id, name and gender are each one
      # value: Rails would keep only the last of a repeat, and a comma list of
      # ids would be read as one id. A blank _id or name (`name=`, or only
      # whitespace, Unicode whitespace included) is refused, not read as
      # absent; a bare `name` is refused with the other bare keys. birthdate
      # may repeat (a range).
      def validate_patient_search_values!
        repeated = SINGLE_VALUED.find { |key| Array(raw_query[key]).length > 1 }
        return refuse_search_parameter(repeated, "given once") if repeated

        blank = %w[_id name].find { |key| raw_query.key?(key) && raw_query[key].blank? }
        return refuse_search_parameter(blank, "a non-blank value") if blank
        return refuse_search_parameter("_id", "one id") if params[:_id].to_s.include?(",")

        validate_patient_identifier! if raw_query.key?("identifier")
        return if performed?
        return unless params.key?(:gender) && GENDERS.exclude?(params[:gender])

        refuse_search_parameter("gender", "one of #{GENDERS.join(', ')}")
      end

      # One identifier, as system|value, |value or value, in a system this
      # server serves. A list (repeated or comma-separated) is refused rather
      # than matched as any of them, as is a system with no value.
      def validate_patient_identifier!
        values = Array(raw_query["identifier"])
        value = values.first.to_s
        if values.length != 1 || value.empty? || value.count("|") > 1 || value.include?(",") || value.end_with?("|")
          return refuse_search_parameter("identifier", "one system|value, |value or value")
        end

        system, = patient_identifier
        return if system.nil? || system == "" || IDENTIFIER_SYSTEMS.include?(system)

        refuse_unsupported("identifier", system, IDENTIFIER_SYSTEMS)
      end
    end
  end
end
