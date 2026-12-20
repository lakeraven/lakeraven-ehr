# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # ProvenanceStore.derived_for (#1017) and the boundary of the US Core profile.
    class ProvenanceStoreDerivedTest < ActiveSupport::TestCase
      test "derives one Provenance per served resource with an id, targeting its patient-scoped id" do
        derived = ProvenanceStore.derived_for("1", [ { resourceType: "Procedure", id: "7001" },
                                                     { resourceType: "Procedure", id: nil } ])

        assert_equal [ "procedure-7001" ], derived.map(&:fhir_id)
        assert_equal "Procedure/1-7001", derived.first.to_fhir.dig(:target, 0, :reference)
        assert_nil derived.first.recorded
      end

      test "a stored Provenance with a known agent carries no US Core profile" do
        stored = Provenance.new(target_type: "Patient", target_id: "rpms-1", agent_type: "performer",
                                agent_who_type: "Practitioner", agent_who_id: "101")

        assert_not stored.to_fhir.key?(:meta)
        assert_kind_of Hash, stored.to_fhir.dig(:agent, 0, :type)
        assert_equal "performer", stored.to_fhir.dig(:agent, 0, :type, :coding, 0, :code)
      end
    end
  end
end
