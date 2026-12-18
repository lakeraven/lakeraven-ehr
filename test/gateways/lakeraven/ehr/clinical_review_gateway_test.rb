# frozen_string_literal: true

require "test_helper"

# ClinicalReviewGateway.last_allergy_review (#1302): the newest ALLERGY LIST
# REVIEWED on the patient's visits, read through RpmsRpc::ClinicalReview.for_visit.
# Read only. All data synthetic.
module Lakeraven
  module EHR
    class ClinicalReviewGatewayLastAllergyReviewTest < ActiveSupport::TestCase
      DFN = 4
      NEWER = { visit_ien: 4, datetime: Time.utc(2026, 12, 1, 9), location: "SYNTHETIC CLINIC", locked: false }.freeze
      OLDER = { visit_ien: 3, datetime: Time.utc(2026, 11, 1, 9), location: "SYNTHETIC CLINIC B", locked: false }.freeze

      # Defaults are a VueCentric-filed row: ENCOUNTER PROVIDER (1204) is ENTERED
      # BY (1.02), and EVENT DATE (1201) is empty.
      def row(ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", entered_at: "DEC 01, 2026@09:15",
              entered_by: "PROVIDER,SYNTHETIC", visit_date: "DEC 01, 2026@09:00", event_at: "",
              encounter_provider: "PROVIDER,SYNTHETIC")
        { ien: ien, action: action, kind: kind, visit_date: visit_date, entered_at: entered_at,
          entered_by: entered_by, event_at: event_at, encounter_provider: encounter_provider }
      end

      # A row keyed in PCC data entry (ALR1^APCDAALG): the reviewer is ENCOUNTER
      # PROVIDER and the review date EVENT DATE; ENTERED BY and DATE ENTERED are
      # the data-entry clerk and the keying date.
      PCC_KEYED = { ien: 15, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 02, 2026@08:00",
                    entered_at: "DEC 03, 2026@14:00", entered_by: "CLERK,SYNTHETIC", event_at: "DEC 02, 2026@08:00",
                    encounter_provider: "PROVIDER,SYNTHETIC" }.freeze

      PROBLEM_REVIEW = { ien: 13, action: "7~PROBLEM LIST REVIEWED", kind: "P", visit_date: "DEC 01, 2026@09:00",
                         entered_at: "DEC 01, 2026@09:20", entered_by: "PROVIDER,SYNTHETIC", event_at: "",
                         encounter_provider: "PROVIDER,SYNTHETIC" }.freeze

      # Stubs the visit list and for_visit (answers keyed by visit IEN; a value
      # that is a Class is raised). Yields the visit IENs for_visit was asked for.
      def with_rpms(visits:, answers:)
        asked = []
        restore_for_visit = StubHelpers.install_singleton_method(::RpmsRpc::ClinicalReview, :for_visit) do |_dfn, visit_ien|
          asked << visit_ien.to_s
          answer = answers.fetch(visit_ien.to_i, [])
          answer.is_a?(Class) ? raise(answer, "SECRET-BROKER-DETAIL") : answer
        end
        restore_record = StubHelpers.install_singleton_method(::RpmsRpc::ClinicalReview, :record) do |*|
          raise "ClinicalReview.record must never be called by a read"
        end
        StubHelpers.with_stub(EncounterGateway, :visits, visits) { yield asked }
      ensure
        restore_for_visit&.call
        restore_record&.call
      end

      def last_review = ClinicalReviewGateway.last_allergy_review(DFN)

      test "the review on the newest visit is answered, and older visits are not read" do
        with_rpms(visits: [ NEWER, OLDER ], answers: { 4 => [ PROBLEM_REVIEW, row ], 3 => [ row(ien: 9) ] }) do |asked|
          assert_equal({ visit_ien: 4, visit_date: "DEC 01, 2026@09:00", reviewed_at: "DEC 01, 2026@09:15",
                         reviewed_by: "PROVIDER,SYNTHETIC", location: "SYNTHETIC CLINIC" }, last_review)
          assert_equal [ "4" ], asked
        end
      end

      test "a review on an older visit is found when the newest has none" do
        older = row(visit_date: "NOV 01, 2026@09:00", entered_at: "NOV 01, 2026@09:10")
        with_rpms(visits: [ NEWER, OLDER ], answers: { 4 => [], 3 => [ older ] }) do |asked|
          review = last_review
          assert_equal 3, review[:visit_ien]
          assert_equal "NOV 01, 2026@09:10", review[:reviewed_at]
          assert_equal "SYNTHETIC CLINIC B", review[:location]
          assert_equal [ "4", "3" ], asked
        end
      end

      test "the last allergy review row of the visit is answered" do
        later = row(ien: 14, entered_at: "DEC 01, 2026@10:00", entered_by: "NURSE,SYNTHETIC",
                    encounter_provider: "NURSE,SYNTHETIC")
        with_rpms(visits: [ NEWER ], answers: { 4 => [ row, later ] }) do
          assert_equal "NURSE,SYNTHETIC", last_review[:reviewed_by]
          assert_equal "DEC 01, 2026@10:00", last_review[:reviewed_at]
        end
      end

      test "a PCC-keyed review answers the encounter provider and the event date, not the clerk" do
        with_rpms(visits: [ NEWER ], answers: { 4 => [ PCC_KEYED ] }) do
          review = last_review
          assert_equal "PROVIDER,SYNTHETIC", review[:reviewed_by]
          assert_equal "DEC 02, 2026@08:00", review[:reviewed_at]
          assert_equal({ visit_ien: 4, visit_date: "DEC 02, 2026@08:00", reviewed_at: "DEC 02, 2026@08:00",
                         reviewed_by: "PROVIDER,SYNTHETIC", location: "SYNTHETIC CLINIC" }, review)
        end
      end

      test "blank encounter_provider and event_at fall back to entered_by and entered_at" do
        filed = row(entered_by: "NURSE,SYNTHETIC", entered_at: "DEC 01, 2026@09:30", encounter_provider: "", event_at: "")
        with_rpms(visits: [ NEWER ], answers: { 4 => [ filed ] }) do
          assert_equal "NURSE,SYNTHETIC", last_review[:reviewed_by]
          assert_equal "DEC 01, 2026@09:30", last_review[:reviewed_at]
        end
      end

      test "missing encounter_provider and event_at fall back to entered_by and entered_at" do
        filed = row(entered_by: "NURSE,SYNTHETIC", entered_at: "DEC 01, 2026@09:30").except(:encounter_provider, :event_at)
        with_rpms(visits: [ NEWER ], answers: { 4 => [ filed ] }) do
          assert_equal "NURSE,SYNTHETIC", last_review[:reviewed_by]
          assert_equal "DEC 01, 2026@09:30", last_review[:reviewed_at]
        end
      end

      test "whitespace-only encounter_provider and event_at fall back to entered_by and entered_at" do
        filed = row(entered_by: "NURSE,SYNTHETIC", entered_at: "DEC 01, 2026@09:30", encounter_provider: "  ",
                    event_at: " ")
        with_rpms(visits: [ NEWER ], answers: { 4 => [ filed ] }) do
          assert_equal "NURSE,SYNTHETIC", last_review[:reviewed_by]
          assert_equal "DEC 01, 2026@09:30", last_review[:reviewed_at]
        end
      end

      test "an encounter provider with a blank entered_by answers the encounter provider" do
        filed = row(entered_by: " ", encounter_provider: "PROVIDER,SYNTHETIC")
        with_rpms(visits: [ NEWER ], answers: { 4 => [ filed ] }) do
          assert_equal "PROVIDER,SYNTHETIC", last_review[:reviewed_by]
        end
      end

      test "an event date with a blank entered_at answers the event date" do
        filed = row(entered_at: "", event_at: "DEC 01, 2026@08:45")
        with_rpms(visits: [ NEWER ], answers: { 4 => [ filed ] }) do
          assert_equal "DEC 01, 2026@08:45", last_review[:reviewed_at]
        end
      end

      test "nil when no visit records ALLERGY LIST REVIEWED; a problem list review is not one" do
        with_rpms(visits: [ NEWER, OLDER ], answers: { 4 => [ PROBLEM_REVIEW ], 3 => [] }) do
          assert_nil last_review
        end
      end

      test "nil for a patient with no visits" do
        with_rpms(visits: [], answers: {}) { |asked| assert_nil last_review; assert_empty asked }
      end

      {
        "an RPMS error row" => { visits: [ NEWER ], answers: { 4 => [ { ien: -1, action: "Visit not found" } ] } },
        "for_visit answering a non-Array" => { visits: [ NEWER ], answers: { 4 => "Visit not found" } },
        "visits answering a non-Array" => { visits: nil, answers: {} },
        "a row that is not a Hash" => { visits: [ NEWER ], answers: { 4 => [ "12^5~ALLERGY LIST REVIEWED" ] } },
        "an action without <digits>~<text>" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "ALLERGY LIST REVIEWED" } ] } },
        "a blank entered_by" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00", entered_at: "DEC 01, 2026@09:15", entered_by: "" } ] } },
        "a blank entered_at" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00", entered_at: " ", entered_by: "PROVIDER,SYNTHETIC" } ] } },
        "a blank visit_date" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: " ", entered_at: "DEC 01, 2026@09:15", entered_by: "PROVIDER,SYNTHETIC" } ] } },
        "a missing visit_date" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", entered_at: "DEC 01, 2026@09:15", entered_by: "PROVIDER,SYNTHETIC" } ] } },
        "blank encounter_provider and entered_by" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00", entered_at: "DEC 01, 2026@09:15", entered_by: " ", event_at: "DEC 01, 2026@09:10", encounter_provider: "" } ] } },
        "missing encounter_provider and entered_by" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00", entered_at: "DEC 01, 2026@09:15", event_at: "DEC 01, 2026@09:10" } ] } },
        "blank event_at and entered_at" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00", entered_at: "", entered_by: "CLERK,SYNTHETIC", event_at: "  ", encounter_provider: "PROVIDER,SYNTHETIC" } ] } },
        "missing event_at and entered_at" => { visits: [ NEWER ], answers: { 4 => [ { ien: 12, action: "5~ALLERGY LIST REVIEWED", kind: "A", visit_date: "DEC 01, 2026@09:00", entered_by: "CLERK,SYNTHETIC", encounter_provider: "PROVIDER,SYNTHETIC" } ] } },
        "a blank visit_date on a PCC-keyed row" => { visits: [ NEWER ], answers: { 4 => [ PCC_KEYED.merge(visit_date: "") ] } },
        "a missing visit_date on a PCC-keyed row" => { visits: [ NEWER ], answers: { 4 => [ PCC_KEYED.except(:visit_date) ] } },
        "a visit row without a positive visit_ien" => { visits: [ NEWER.merge(visit_ien: 0) ], answers: {} }
      }.each do |label, rpms|
        test "#{label} raises UnusableAnswer, never nil" do
          assert ClinicalReviewGateway::UnusableAnswer < StandardError
          with_rpms(**rpms) do
            assert_raises(ClinicalReviewGateway::UnusableAnswer) { last_review }
          end
        end
      end

      [ RpmsRpc::Client::ConnectionError, RpmsRpc::Error, IOError, RpmsRpc::NotConfiguredError ].each do |error|
        test "#{error} from for_visit propagates unchanged" do
          with_rpms(visits: [ NEWER ], answers: { 4 => error }) do
            assert_raises(error) { last_review }
          end
        end
      end

      # Synthetic visit rows, newest first, visit_ien 1..count.
      def synthetic_visits(count)
        (1..count).map do |ien|
          { visit_ien: ien, datetime: Time.utc(2026, 12, 1, 9) - (ien * 86_400), location: "SYNTHETIC CLINIC", locked: false }
        end
      end

      test "MAX_VISITS_READ is a public Integer constant equal to 50" do
        assert_kind_of Integer, ClinicalReviewGateway::MAX_VISITS_READ
        assert_equal 50, ClinicalReviewGateway::MAX_VISITS_READ
      end

      test "a review on the MAX_VISITS_READ-th visit is answered, and no later visit is read" do
        max = ClinicalReviewGateway::MAX_VISITS_READ
        with_rpms(visits: synthetic_visits(max + 10), answers: { max => [ row ] }) do |asked|
          review = last_review
          assert_equal max, review[:visit_ien]
          assert_equal "DEC 01, 2026@09:15", review[:reviewed_at]
          assert_equal "SYNTHETIC CLINIC", review[:location]
          assert_equal (1..max).map(&:to_s), asked
        end
      end

      test "more than MAX_VISITS_READ visits with no review among them raises UnusableAnswer, never nil" do
        max = ClinicalReviewGateway::MAX_VISITS_READ
        with_rpms(visits: synthetic_visits(max + 1), answers: { max + 1 => [ row ] }) do |asked|
          assert_raises(ClinicalReviewGateway::UnusableAnswer) { last_review }
          assert_equal max, asked.size
          assert_equal (1..max).map(&:to_s), asked
        end
      end

      test "exactly MAX_VISITS_READ visits with no review answers nil" do
        max = ClinicalReviewGateway::MAX_VISITS_READ
        with_rpms(visits: synthetic_visits(max), answers: {}) do |asked|
          assert_nil last_review
          assert_equal max, asked.size
        end
      end

      test "a backend without pcc_screens raises FeatureUnavailable before reading RPMS" do
        Lakeraven::EHR::BackendRegistry.register(:no_pcc_test, client: -> { FakeBroker.new }, capabilities: [])
        Lakeraven::EHR.configuration.backend = :no_pcc_test
        with_rpms(visits: [ NEWER ], answers: { 4 => [ row ] }) do |asked|
          error = assert_raises(FeatureUnavailable) { last_review }
          assert_equal :pcc_screens, error.capability
          assert_empty asked
        end
      ensure
        Lakeraven::EHR::BackendRegistry.unregister(:no_pcc_test)
        Lakeraven::EHR.configuration.backend = :rpms
      end
    end
  end
end
