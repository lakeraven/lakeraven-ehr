# frozen_string_literal: true

module Lakeraven
  module EHR
    # What the chart says about the allergy list's last review (#1302):
    # reviewed (with the gateway's review Hash), not reviewed, or unreadable
    # (the read failed, which is neither of the others).
    class AllergyReviewStatus
      STATES = %w[reviewed not-reviewed unreadable].freeze

      attr_reader :state

      def self.from(review) = review ? new("reviewed", review) : new("not-reviewed")
      def self.unreadable = new("unreadable")

      def initialize(state, review = nil)
        @state = state
        @review = review
      end

      # Plain text; the view escapes it.
      def text
        case state
        when "reviewed" then reviewed_text
        when "not-reviewed" then "Allergy list not reviewed"
        else "Review status could not be read"
        end
      end

      private

      def reviewed_text
        sentence = "Allergy list last reviewed #{@review[:reviewed_at]} by #{@review[:reviewed_by]}, " \
                   "on the visit of #{@review[:visit_date]}"
        @review[:location].to_s.strip.empty? ? sentence : "#{sentence} at #{@review[:location]}"
      end
    end
  end
end
