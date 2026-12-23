# frozen_string_literal: true

module Lakeraven
  module EHR
    # What the chart says about the allergy list's last review (#1302):
    # reviewed (with the gateway's review Hash), or unreadable. Fails closed:
    # no review found is unknown, never "not reviewed", because VISITLST does
    # not list every visit (e.g. PCC event visits with no hospital location, on
    # which RPMS can file ALLERGY LIST REVIEWED). Until a patient-wide review
    # read exists, no review in the listed visits says nothing about the rest.
    class AllergyReviewStatus
      STATES = %w[reviewed unreadable].freeze

      attr_reader :state

      def self.from(review) = review ? new("reviewed", review) : unreadable
      def self.unreadable = new("unreadable")

      def initialize(state, review = nil)
        @state = state
        @review = review
      end

      # Plain text; the view escapes it.
      def text
        case state
        when "reviewed" then reviewed_text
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
