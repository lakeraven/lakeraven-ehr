# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class AllergyReviewStatusTest < ActiveSupport::TestCase
      REVIEW = { visit_date: "DEC 01, 2026@09:00", reviewed_at: "DEC 01, 2026@09:15",
                 reviewed_by: "PROVIDER,SYNTHETIC", location: "SYNTHETIC CLINIC" }.freeze

      test "reviewed text names date, reviewer, visit and location" do
        status = AllergyReviewStatus.from(REVIEW)
        assert_equal "reviewed", status.state
        assert_equal "Allergy list last reviewed DEC 01, 2026@09:15 by PROVIDER,SYNTHETIC, " \
                     "on the visit of DEC 01, 2026@09:00 at SYNTHETIC CLINIC", status.text
      end

      test "location is left out when blank" do
        assert_no_match(/ at /, AllergyReviewStatus.from(REVIEW.merge(location: " ")).text)
      end

      test "unreadable is its own state and says the review status could not be read" do
        assert_equal "unreadable", AllergyReviewStatus.unreadable.state
        assert_equal "Review status could not be read", AllergyReviewStatus.unreadable.text
      end

      # VISITLST does not list every visit (PCC data entry's event visits), so no
      # review found on the listed visits is not "not reviewed": it fails closed.
      test "nil is unreadable, exactly as unreadable is, never not reviewed" do
        status = AllergyReviewStatus.from(nil)
        assert_equal "unreadable", status.state
        assert_equal "Review status could not be read", status.text
        assert_equal AllergyReviewStatus.unreadable.state, status.state
        assert_equal AllergyReviewStatus.unreadable.text, status.text
      end

      test "STATES is exactly reviewed and unreadable" do
        assert_equal %w[reviewed unreadable], AllergyReviewStatus::STATES
      end

      test "no state or text says not reviewed" do
        statuses = [ AllergyReviewStatus.from(REVIEW), AllergyReviewStatus.from(nil), AllergyReviewStatus.unreadable ]
        AllergyReviewStatus::STATES.each { |state| assert_no_match(/not[ -]reviewed/i, state) }
        statuses.each do |status|
          assert_no_match(/not[ -]reviewed/i, status.state)
          assert_no_match(/not reviewed/i, status.text)
        end
      end
    end
  end
end
