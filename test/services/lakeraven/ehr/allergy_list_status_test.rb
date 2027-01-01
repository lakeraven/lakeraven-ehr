# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # #1304: the banner says which of these RPMS answered. Absence of data is
    # never "no allergies": "No known allergies" only for an NKA assessment;
    # a list withheld (no read scope, or an RPMS refusal, and nothing else)
    # says so; anything else that did not load, an egress filter that removed
    # entries included, is "Allergies could not be loaded". Withheld and
    # could-not-be-loaded are warnings.
    class AllergyListStatusTest < ActiveSupport::TestCase
      WITHHELD_TEXT = "Allergy list withheld"
      NOT_LOADED_TEXT = "Allergies could not be loaded"
      NKA_TEXT = "No known allergies"

      # -- NKA ---------------------------------------------------------------

      test "an NKA assessment passed whole is none-recorded and says No known allergies" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 0, filtered_names: [], verified_absence: true
        )

        assert status.none_recorded?
        assert_equal AllergyListStatus::NONE_RECORDED, status.state
        assert_equal NKA_TEXT, status.text
        assert_equal "0", status.count_label
        refute status.warning?
        refute status.withheld?
      end

      # -- Could not be loaded -------------------------------------------------

      test "not_loaded says Allergies could not be loaded and is a warning" do
        status = AllergyListStatus.not_loaded

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
        assert_equal "—", status.count_label
        assert status.warning?
        refute status.withheld?
      end

      test "an unassessed or indeterminate answer could not be loaded, never no assessment nor NKA" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 0, filtered_names: [], verified_absence: false
        )

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
        refute_match(/no known allergies/i, status.text)
        refute_includes status.text, "No allergy assessment recorded"
        assert status.warning?
      end

      test "a failed read could not be loaded" do
        status = AllergyListStatus.from_counts(source_status: :error, source_count: 0, filtered_names: nil)

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
        assert status.warning?
      end

      test "a filter that did not return a countable list could not be loaded, not withheld" do
        status = AllergyListStatus.from_counts(source_status: :ok, source_count: 2, filtered_names: nil)

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
      end

      test "a dropped foreign-owned row with no names left could not be loaded, not withheld" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 0, filtered_names: [], verified_absence: true, dropped_count: 1
        )

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
      end

      test "a conflicting reply with no names could not be loaded, not withheld" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 1, filtered_names: [], conflict: true
        )

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
      end

      # -- Withheld ------------------------------------------------------------

      test "withheld builds the withheld state" do
        status = AllergyListStatus.withheld

        assert_equal "withheld", AllergyListStatus::WITHHELD
        assert_equal AllergyListStatus::WITHHELD, status.state
        assert status.withheld?
        assert status.warning?
        refute status.loaded?
        refute status.none_recorded?
        assert_equal WITHHELD_TEXT, status.text
        assert_equal "—", status.count_label
        assert_empty status.names
      end

      test "from_counts with withheld: true and no names is withheld" do
        status = AllergyListStatus.from_counts(
          source_status: :error, source_count: 0, filtered_names: nil, withheld: true
        )

        assert status.withheld?
        assert_equal WITHHELD_TEXT, status.text
        assert_equal "—", status.count_label
      end

      # Amendment (#1304 gate): missing entries are absence of data, not a
      # refusal, and marking only patients whose every allergy was filtered
      # would single out patients with protected entries.
      test "an egress filter that removed every entry could not be loaded, not withheld" do
        status = AllergyListStatus.from_counts(source_status: :ok, source_count: 2, filtered_names: [])

        refute status.withheld?
        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
        assert status.warning?
        assert_equal "—", status.count_label
        refute_equal "0", status.count_label
      end

      test "an egress filter that removed the only entry could not be loaded, not withheld" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 1, filtered_names: [], verified_absence: false
        )

        refute status.withheld?
        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
        assert status.warning?
      end

      test "from_counts with withheld: true never hides names that passed" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 2, filtered_names: [ "Penicillin" ], withheld: true
        )

        refute status.withheld?
        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal [ "Penicillin" ], status.names
        assert_equal "Penicillin — #{AllergyListStatus::INCOMPLETE_LIST}", status.text
        refute status.warning?
        assert_equal "1", status.count_label
      end

      test "from_counts with withheld: true and an empty name list is withheld" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 0, filtered_names: [], withheld: true
        )

        assert status.withheld?
        assert_equal WITHHELD_TEXT, status.text
        assert_equal "—", status.count_label
      end

      test "withheld text never says why nor reads as empty" do
        text = AllergyListStatus.withheld.text

        refute_match(/sensitive|restricted|part 2|permission/i, text)
        refute_match(/no known allergies/i, text)
        refute_includes text, "None recorded"
        refute_includes text, "No allergy assessment recorded"
      end

      # -- names_in: only a usable allergy bundle is countable ---------------

      test "names_in is nil for an OperationOutcome" do
        assert_nil AllergyListStatus.names_in({ resourceType: "OperationOutcome", issue: [] })
      end

      test "names_in is nil for a Bundle with no entry key" do
        assert_nil AllergyListStatus.names_in({ resourceType: "Bundle" })
      end

      test "names_in is nil for a Bundle whose entry is nil" do
        assert_nil AllergyListStatus.names_in({ resourceType: "Bundle", entry: nil })
      end

      test "names_in is nil for an empty Hash" do
        assert_nil AllergyListStatus.names_in({})
      end

      test "names_in is nil for a Bundle whose entry is not an Array" do
        assert_nil AllergyListStatus.names_in({ resourceType: "Bundle", entry: { resource: {} } })
      end

      test "names_in is nil for a Bundle carrying a non-allergy resource" do
        payload = {
          resourceType: "Bundle",
          entry: [ { resource: { resourceType: "Patient", id: "990001" } } ]
        }

        assert_nil AllergyListStatus.names_in(payload)
      end

      test "names_in is nil when an allergy sits beside a non-allergy resource" do
        payload = {
          resourceType: "Bundle",
          entry: [
            { resource: { resourceType: "AllergyIntolerance", code: { text: "Penicillin" } } },
            { resource: { resourceType: "Patient", id: "990001" } }
          ]
        }

        assert_nil AllergyListStatus.names_in(payload)
      end

      test "names_in is an empty list for a Bundle with entry []" do
        assert_equal [], AllergyListStatus.names_in({ resourceType: "Bundle", entry: [] })
      end

      test "names_in reads a Bundle with symbol keys" do
        payload = {
          resourceType: "Bundle",
          entry: [ { resource: { resourceType: "AllergyIntolerance", code: { text: "Penicillin" } } } ]
        }

        assert_equal [ "Penicillin" ], AllergyListStatus.names_in(payload)
      end

      test "names_in reads a Bundle with string keys" do
        payload = {
          "resourceType" => "Bundle",
          "entry" => [ { "resource" => { "resourceType" => "AllergyIntolerance", "code" => { "text" => "Penicillin" } } } ]
        }

        assert_equal [ "Penicillin" ], AllergyListStatus.names_in(payload)
      end

      test "names_in reads a string-keyed empty Bundle as an empty list" do
        assert_equal [], AllergyListStatus.names_in({ "resourceType" => "Bundle", "entry" => [] })
      end

      [
        { resourceType: "Bundle" },
        { resourceType: "OperationOutcome", issue: [] }
      ].each do |answer|
        test "an NKA reading whose filter answered #{answer[:resourceType]} #{answer.keys.join("/")} could not be loaded" do
          status = AllergyListStatus.from_counts(
            source_status: :ok, source_count: 0, filtered_names: AllergyListStatus.names_in(answer),
            verified_absence: true
          )

          assert_equal AllergyListStatus::NOT_LOADED, status.state
          assert_equal NOT_LOADED_TEXT, status.text
          refute_equal NKA_TEXT, status.text
          refute status.none_recorded?
          assert status.warning?
        end
      end

      # -- Partial and loaded keep today's behaviour --------------------------

      test "a filter that removed some entries keeps the names that passed as incomplete" do
        status = AllergyListStatus.from_counts(source_status: :ok, source_count: 2, filtered_names: [ "Penicillin" ])

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal "Penicillin — #{AllergyListStatus::INCOMPLETE_LIST}", status.text
        assert_equal "1", status.count_label
        refute status.withheld?
      end

      test "a loaded list is its names and not a warning" do
        status = AllergyListStatus.from_counts(
          source_status: :ok, source_count: 2, filtered_names: [ "Penicillin", "Shellfish" ]
        )

        assert status.loaded?
        assert_equal "Penicillin, Shellfish", status.text
        refute status.warning?
        refute status.withheld?
      end

      # -- AllergySource -----------------------------------------------------

      test "AllergySource passes withheld when RPMS refused the read" do
        source = AllergySource.fetch(log_label: "[x]") do
          raise ::RpmsRpc::Client::RpcRefusedError, "synthetic refusal"
        end

        assert_equal RpmsReadFailure::REFUSED, source.failure.cause
        status = source.to_list_status(nil)
        assert status.withheld?
        assert_equal WITHHELD_TEXT, status.text
      end

      test "AllergySource on a broker RpcError could not be loaded" do
        source = AllergySource.fetch(log_label: "[x]") { raise ::RpmsRpc::Client::RpcError, "synthetic" }

        status = source.to_list_status(nil)
        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
      end

      test "AllergySource on a timeout could not be loaded" do
        source = AllergySource.fetch(log_label: "[x]") { raise Timeout::Error, "synthetic" }

        assert_equal RpmsReadFailure::FAILED, source.failure.cause
        status = source.to_list_status(nil)
        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_equal NOT_LOADED_TEXT, status.text
      end

      # -- PatientBannerLoader -----------------------------------------------

      test "PatientBannerLoader without AllergyIntolerance read is withheld, and reads no allergies" do
        dfn = 990_772
        orig_find = Patient.method(:find_by_dfn)
        Patient.define_singleton_method(:find_by_dfn) do |requested|
          next nil unless requested.to_i == dfn

          Patient.new(dfn: dfn, name: "SYNTH,WITHHELD", sex: "F", dob: Date.new(1990, 1, 15))
        end
        reads = []
        klass = SupplementalClinicalResources
        orig_read = klass.method(:merged_allergy_intolerances_for_patient)
        klass.define_singleton_method(:merged_allergy_intolerances_for_patient) do |requested|
          reads << requested
          []
        end

        banner = PatientBannerLoader.new(
          dfn: dfn,
          can_read: ->(scope) { scope == "Patient" },
          filter: ->(resource) { resource }
        ).load

        refute banner.empty?
        assert banner.allergies.withheld?
        assert_equal WITHHELD_TEXT, banner.allergies.text
        assert_empty reads, "a session that may not read allergies does not read them"
      ensure
        Patient.define_singleton_method(:find_by_dfn, orig_find) if orig_find
        klass.define_singleton_method(:merged_allergy_intolerances_for_patient, orig_read) if orig_read
      end

      # An NKA reading proves nothing about egress unless the filter handed
      # back a countable allergy bundle.
      [
        { resourceType: "Bundle" },
        { resourceType: "OperationOutcome", issue: [] }
      ].each do |answer|
        test "PatientBannerLoader with an NKA reading and a filter answering #{answer[:resourceType]} #{answer.keys.join("/")} could not be loaded" do
          dfn = 990_773
          orig_find = Patient.method(:find_by_dfn)
          Patient.define_singleton_method(:find_by_dfn) do |requested|
            next nil unless requested.to_i == dfn

            Patient.new(dfn: dfn, name: "SYNTH,NKAFILTER", sex: "F", dob: Date.new(1990, 1, 15))
          end
          klass = SupplementalClinicalResources
          orig_read = klass.method(:merged_allergy_intolerances_for_patient)
          klass.define_singleton_method(:merged_allergy_intolerances_for_patient) do |_requested|
            AllergyIntoleranceReading.new([], assessed: true, nka: true)
          end

          banner = PatientBannerLoader.new(
            dfn: dfn,
            can_read: ->(_scope) { true },
            filter: lambda { |payload|
              type = payload[:resourceType] || payload["resourceType"]
              type == "Patient" ? payload : answer
            }
          ).load

          refute banner.empty?, "the patient is shown, so the allergy field is the one under test"
          status = banner.allergies
          assert_equal AllergyListStatus::NOT_LOADED, status.state
          assert_equal NOT_LOADED_TEXT, status.text
          refute status.none_recorded?
          assert status.warning?
        ensure
          Patient.define_singleton_method(:find_by_dfn, orig_find) if orig_find
          klass.define_singleton_method(:merged_allergy_intolerances_for_patient, orig_read) if orig_read
        end
      end
    end
  end
end
