# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class AllergyListStatusPartialStyleTest < ActiveSupport::TestCase
      test "a partial list with names is not warning" do
        status = AllergyListStatus.not_loaded([ "Penicillin" ])

        assert_equal AllergyListStatus::NOT_LOADED, status.state
        assert_not status.warning?
      end

      test "an unknown list with no names and a withheld list are warning" do
        assert_predicate AllergyListStatus.not_loaded, :warning?
        assert_predicate AllergyListStatus.withheld, :warning?
      end
    end
  end
end
