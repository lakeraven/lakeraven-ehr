# frozen_string_literal: true

require "test_helper"

# Tests for PractitionerGateway — the repository layer that owns
# all RPMS RPC details for practitioner/provider data.
# Uses the stand-in's baseline (test/support/rpms_stand_in/baseline.rb).
module Lakeraven
  module EHR
    class PractitionerGatewayTest < ActiveSupport::TestCase
      # === find ===

      test "find returns practitioner by IEN when IEN matches session user" do
        # ORWU USERINFO returns the AUTHENTICATED session user only.
        # name + ien are surfaceable; title, service_section, specialty,
        # npi, dea_number, phone, provider_class come from a different
        # RPC not currently mapped (see rpms-rpc rr-fyf for the rationale).
        practitioner = PractitionerGateway.find(101)

        assert_not_nil practitioner, "Should find practitioner"
        assert_instance_of Practitioner, practitioner
        assert_equal 101, practitioner.ien
        assert_equal "MARTINEZ,SARAH", practitioner.name
      end

      test "find returns nil for IEN that does not match session user" do
        # ORWU USERINFO can't look up arbitrary IENs — see rpms-rpc rr-fyf.
        practitioner = PractitionerGateway.find(102)

        assert_nil practitioner
      end

      test "find returns nil for invalid IEN" do
        practitioner = PractitionerGateway.find(999999)

        assert_nil practitioner, "Should return nil for non-existent practitioner"
      end

      # === search ===

      test "search returns practitioners matching name" do
        practitioners = PractitionerGateway.search("M")

        assert practitioners.is_a?(Array), "Should return array"
        assert practitioners.length >= 1, "Should find at least one match"

        practitioners.each do |prac|
          assert_instance_of Practitioner, prac
          assert prac.name.present?, "Practitioner should have name"
        end
      end

      test "search returns empty array when no matches" do
        practitioners = PractitionerGateway.search("ZZZZNONEXISTENT")

        assert practitioners.is_a?(Array), "Should return array"
        assert_equal 0, practitioners.length
      end

      # === roles ===

      test "roles builds one role per usable division from RpmsRpc::Practitioner.roles" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
          duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: "MEDICINE",
          divisions: [ { ien: 1, name: "Example Health Center" }, { ien: 3, name: nil } ], user_classes: []
        })

        roles = PractitionerGateway.roles(101)

        assert_equal 1, roles.length
        fhir = roles.first.to_fhir.deep_stringify_keys
        assert_equal "PractitionerRole", fhir["resourceType"]
        assert_equal "101-1", fhir["id"]
        assert_equal "Practitioner/101", fhir.dig("practitioner", "reference")
        assert_equal "Organization/1", fhir.dig("organization", "reference")
        assert_equal [ { "text" => "PHYSICIAN" } ], fhir["code"]
      end

      test "roles is empty when RPMS answers nil" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 102, with: nil)

        assert_equal [], PractitionerGateway.roles(102)
      end

      test "roles yields one role for duplicate division iens, first wins" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
          duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: nil,
          divisions: [ { ien: 1, name: "Example Health Center" }, { ien: 1, name: "Example Health Center" } ],
          user_classes: []
        })

        roles = PractitionerGateway.roles(101)

        assert_equal 1, roles.length
        assert_equal "101-1", roles.first.id
      end

      test "roles accepts positive integer and digit String iens and drops the rest" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
          duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: nil,
          divisions: [ { ien: 0, name: "Zero Clinic" }, { ien: -1, name: "Negative Clinic" },
                       { ien: "x", name: "Letter Clinic" }, { ien: nil, name: "Nil Clinic" },
                       { ien: "2", name: "Sample Valley Clinic" }, { ien: 3, name: "Example Health Center" } ],
          user_classes: []
        })

        assert_equal %w[101-2 101-3], PractitionerGateway.roles(101).map(&:id)
      end

      test "roles drops a division ien longer than 15 digits" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
          duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: nil,
          divisions: [ { ien: ("9" * 16).to_i, name: "Far Clinic" }, { ien: 4, name: "Example Health Center" } ],
          user_classes: []
        })

        assert_equal %w[101-4], PractitionerGateway.roles(101).map(&:id)
      end

      test "roles with a blank String provider class has no code key" do
        RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
          duz: 101, name: "MARTINEZ,SARAH", provider_class: "", service_section: nil,
          divisions: [ { ien: 1, name: "Example Health Center" } ], user_classes: []
        })

        fhir = PractitionerGateway.roles(101).first.to_fhir.deep_stringify_keys
        assert_not fhir.key?("code")
      end

      # === FHIR compatibility ===

      test "practitioner from gateway has FHIR-compatible attributes" do
        practitioner = PractitionerGateway.find(101)

        assert practitioner.respond_to?(:ien), "Should have ien"
        assert practitioner.respond_to?(:name), "Should have name"
        assert practitioner.respond_to?(:specialty), "Should have specialty"
        assert practitioner.respond_to?(:npi), "Should have npi"
        assert practitioner.respond_to?(:to_fhir), "Should be FHIR serializable"
      end

      test "practitioner from gateway is persisted" do
        practitioner = PractitionerGateway.find(101)

        assert practitioner.persisted?, "Practitioner with IEN should be persisted"
      end

      test "can_prescribe_controlled reflects DEA presence on the model" do
        # Verified at the model level — the gateway can't surface a
        # practitioner's DEA number from ORWU USERINFO (see rr-fyf).
        with_dea = Practitioner.new(ien: 101, name: "MARTINEZ,SARAH", dea_number: "AM1234563")
        assert with_dea.can_prescribe_controlled?

        without_dea = Practitioner.new(ien: 102, name: "CHEN,JAMES", dea_number: nil)
        refute without_dea.can_prescribe_controlled?
      end
    end
  end
end
