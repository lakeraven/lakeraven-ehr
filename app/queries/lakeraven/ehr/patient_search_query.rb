# frozen_string_literal: true

module Lakeraven
  module EHR
    # The match set of GET /Patient (_id, identifier, name, gender, birthdate).
    # Sorting, paging, _revinclude, parameter validation and authorization
    # stay in PatientsController.
    #
    # Every parameter given narrows the match set: FHIR search parameters
    # combine with AND. birthdate and gender used to apply only alongside
    # name, and _id discarded every other parameter, so `?birthdate=` alone
    # or `?_id=1&gender=male` returned patients the search had excluded.
    # Each parameter here is declared in FHIR::SearchCapabilities; identifier
    # is not (see there).
    class PatientSearchQuery
      # gender: nil means not searched. birthdate_match: a predicate given each
      # patient's FHIR resource, or nil when birthdate is not searched.
      def initialize(id: nil, identifier: nil, name: nil, gender: nil, birthdate_match: nil)
        @id = id
        @identifier = identifier
        @name = name
        @gender = gender
        @birthdate_match = birthdate_match
      end

      def call
        results = if @id.present?
          patient = Patient.find_by_dfn(@id)
          patient ? [ patient ] : []
        elsif @identifier.present?
          ssn = extract_ssn_from_identifier(@identifier)
          ssn ? Patient.search_by_ssn(ssn) : []
        else
          Patient.search(@name.to_s)
        end
        results = filter_by_name(results) if @name.present? && (@id.present? || @identifier.present?)
        results = results.select { |patient| @birthdate_match.call(fhir_without_race_ethnicity(patient)) } if @birthdate_match
        results = filter_by_gender(results) unless @gender.nil?
        results
      end

      private

      # The patients the name lookup itself would return, among these.
      def filter_by_name(patients)
        named = Patient.search(@name).map { |p| p.dfn.to_s }
        patients.select { |p| named.include?(p.dfn.to_s) }
      end

      def extract_ssn_from_identifier(identifier)
        # Accept system|value format (e.g. http://hl7.org/fhir/sid/us-ssn|111-11-1111)
        parts = identifier.split("|")
        parts.length == 2 ? parts[1] : identifier
      end

      # Compared as served: PatientSerializer is what turns RPMS sex into a
      # FHIR gender, so a patient matches the gender its own resource shows.
      # Gender and birthDate do not depend on race or ethnicity, so this
      # comparison and the birthdate predicate serialize without reading them.
      def filter_by_gender(patients)
        patients.select { |patient| fhir_without_race_ethnicity(patient)[:gender] == @gender }
      end

      def fhir_without_race_ethnicity(patient)
        patient.to_fhir(race_ethnicity: false)
      end
    end
  end
end
