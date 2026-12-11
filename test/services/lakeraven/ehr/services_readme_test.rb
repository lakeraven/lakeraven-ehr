# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ServicesReadmeTest < ActiveSupport::TestCase
      README = Engine.root.join("app/services/lakeraven/ehr/README.md")

      test "engine services README documents the shared Result convention" do
        assert_predicate README, :exist?, "expected #{README} to exist"

        text = README.read
        assert_includes text, "Lakeraven::EHR::Result"
        assert_includes text, "Result.success"
        assert_includes text, "Result.failure"
        assert_includes text, "EncounterLifecycleService"
      end
    end
  end
end
