# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # PatientSearchQuery is the match-set resolution of PatientsController#index
    # (_id, identifier, name, gender, birthdate), taken out of the controller
    # (#263). Sorting, paging, _revinclude, validation and authorization stay
    # in the controller.
    #
    # Patients come from the RPMS stand-in baseline:
    #   1 Anderson,Alice  F 1980-05-15 SSN 111-11-1111
    #   2 MOUSE,MICKEY M  M 2010-02-14
    #   3 DOE,JANE        F 1990-12-25
    class PatientSearchQueryTest < ActiveSupport::TestCase
      SSN_SYSTEM = "http://hl7.org/fhir/sid/us-ssn"

      # -- _id --------------------------------------------------------------

      test "_id returns the patient with that dfn" do
        assert_equal [ "1" ], dfns(search(id: "1"))
      end

      test "_id that matches no patient returns nothing" do
        assert_equal [], search(id: "99999")
      end

      test "_id with a gender the patient does not have returns nothing" do
        assert_equal [], search(id: "2", gender: "female")
      end

      test "_id with the patient's own gender keeps the patient" do
        assert_equal [ "2" ], dfns(search(id: "2", gender: "male"))
      end

      test "_id with a name the patient does not match returns nothing" do
        assert_equal [], search(id: "1", name: "MOUSE")
      end

      test "_id with a name the patient matches keeps the patient" do
        assert_equal [ "1" ], dfns(search(id: "1", name: "ANDERSON"))
      end

      # -- identifier -------------------------------------------------------

      test "identifier in system|value form searches by the value" do
        with_recording_stub(Patient, :search_by_ssn, []) do |calls|
          search(identifier: "#{SSN_SYSTEM}|111-11-1111")
          assert_equal [ [ "111-11-1111" ] ], calls.map { |c| c[:args] }
        end
      end

      test "identifier with no system searches by the whole string" do
        with_recording_stub(Patient, :search_by_ssn, []) do |calls|
          search(identifier: "111-11-1111")
          assert_equal [ [ "111-11-1111" ] ], calls.map { |c| c[:args] }
        end
      end

      test "identifier with more than two parts searches by the whole string" do
        with_recording_stub(Patient, :search_by_ssn, []) do |calls|
          search(identifier: "a|b|c")
          assert_equal [ [ "a|b|c" ] ], calls.map { |c| c[:args] }
        end
      end

      test "identifier system|value finds the patient" do
        assert_equal [ "1" ], dfns(search(identifier: "#{SSN_SYSTEM}|111-11-1111"))
      end

      test "a bare identifier value finds the patient" do
        assert_equal [ "1" ], dfns(search(identifier: "111-11-1111"))
      end

      test "an identifier nobody has returns nothing" do
        assert_equal [], search(identifier: "#{SSN_SYSTEM}|999-99-9999")
      end

      test "identifier with a name the patient matches keeps the patient" do
        assert_equal [ "1" ], dfns(search(identifier: "111-11-1111", name: "ANDERSON"))
      end

      test "identifier with a name the patient does not match returns nothing" do
        assert_equal [], search(identifier: "111-11-1111", name: "DOE")
      end

      test "_id takes precedence over identifier" do
        with_recording_stub(Patient, :search_by_ssn, []) do |calls|
          assert_equal [ "2" ], dfns(search(id: "2", identifier: "111-11-1111"))
          assert_empty calls
        end
      end

      # -- name -------------------------------------------------------------

      test "name alone is the name lookup" do
        assert_equal [ "3" ], dfns(search(name: "DOE"))
      end

      test "name alone asks Patient.search once with the name" do
        with_recording_stub(Patient, :search, []) do |calls|
          search(name: "DOE")
          assert_equal [ [ "DOE" ] ], calls.map { |c| c[:args] }
        end
      end

      test "no parameters is the empty name lookup" do
        with_recording_stub(Patient, :search, []) do |calls|
          assert_equal [], search
          assert_equal [ [ "" ] ], calls.map { |c| c[:args] }
        end
      end

      test "no parameters returns every patient the empty name lookup returns" do
        assert_equal %w[1 2 3], dfns(search).sort
      end

      # -- gender -----------------------------------------------------------

      test "gender alone keeps the patients whose resource shows that gender" do
        assert_equal %w[1 3], dfns(search(gender: "female")).sort
        assert_equal [ "2" ], dfns(search(gender: "male"))
      end

      test "a gender nobody has returns nothing" do
        assert_equal [], search(gender: "other")
      end

      test "gender narrows the name lookup" do
        assert_equal [], search(name: "DOE", gender: "male")
        assert_equal [ "3" ], dfns(search(name: "DOE", gender: "female"))
      end

      # -- birthdate --------------------------------------------------------

      test "birthdate_match receives each patient's FHIR resource" do
        seen = []
        search(birthdate_match: ->(resource) { seen << resource; true })

        assert_equal 3, seen.length
        seen.each { |resource| assert_kind_of Hash, resource }
        assert_equal %w[1980-05-15 1990-12-25 2010-02-14], seen.map { |r| r[:birthDate] }.sort
        assert_equal %w[1 2 3], seen.map { |r| r[:id].to_s }.sort
      end

      test "birthdate_match is given the resource without race or ethnicity" do
        reads = []
        restore = StubHelpers.install_singleton_method(PatientProfileGateway, :race_ethnicity) do |dfn|
          reads << dfn.to_i
          { races: [], ethnicities: [] }
        end

        seen = []
        result = search(gender: "female", birthdate_match: ->(resource) { seen << resource; true })

        assert_equal %w[1 3], dfns(result).sort
        assert_equal 3, seen.length
        assert_empty reads, "search must not read race or ethnicity (read for #{reads.inspect})"
        expected = Patient.search("").to_h { |patient| [ patient.dfn.to_s, patient.to_fhir(race_ethnicity: false) ] }
        seen.each do |resource|
          assert_equal expected.fetch(resource[:id].to_s), resource
        end
      ensure
        restore&.call
      end

      test "birthdate_match keeps only the patients it accepts" do
        result = search(birthdate_match: ->(resource) { resource[:birthDate] > "1985-01-01" })

        assert_equal %w[2 3], dfns(result).sort
      end

      test "a birthdate_match that accepts nothing returns nothing" do
        assert_equal [], search(birthdate_match: ->(_resource) { false })
      end

      test "a truthy non-boolean from birthdate_match keeps the patient" do
        assert_equal [ "1" ], dfns(search(id: "1", birthdate_match: ->(_resource) { "yes" }))
        assert_equal [], search(id: "1", birthdate_match: ->(_resource) { nil })
      end

      test "birthdate_match and gender both apply" do
        result = search(
          gender: "female",
          birthdate_match: ->(resource) { resource[:birthDate] > "1985-01-01" }
        )

        assert_equal [ "3" ], dfns(result)
      end

      test "birthdate_match narrows an _id search" do
        assert_equal [], search(id: "1", birthdate_match: ->(resource) { resource[:birthDate] > "1985-01-01" })
      end

      # The SSN lookup returns a summary row: no birthDate, gender "unknown".
      test "every parameter narrows" do
        keeps = {
          identifier: "#{SSN_SYSTEM}|111-11-1111",
          name: "ANDERSON",
          gender: "unknown",
          birthdate_match: ->(resource) { resource[:birthDate].nil? }
        }
        assert_equal [ "1" ], dfns(search(**keeps))

        assert_equal [], search(**keeps, identifier: "#{SSN_SYSTEM}|999-99-9999")
        assert_equal [], search(**keeps, name: "DOE")
        assert_equal [], search(**keeps, gender: "female")
        assert_equal [], search(**keeps, birthdate_match: ->(_resource) { false })
      end

      test "returns an Array" do
        assert_kind_of Array, search(id: "1")
        assert_kind_of Array, search(id: "99999")
        assert_kind_of Array, search(name: "DOE")
      end

      private

      def search(**params)
        PatientSearchQuery.new(**params).call
      end

      def dfns(patients)
        patients.map { |patient| patient.dfn.to_s }
      end
    end
  end
end
