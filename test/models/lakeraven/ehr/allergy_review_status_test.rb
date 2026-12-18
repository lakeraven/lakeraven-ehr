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

      test "nil is not reviewed and unreadable is its own state" do
        assert_equal "Allergy list not reviewed on the patient's clinic visits", AllergyReviewStatus.from(nil).text
        assert_equal "unreadable", AllergyReviewStatus.unreadable.state
      end
    end
  end
end
