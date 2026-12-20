# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class RelatedPersonContactSerializerTest < ActiveSupport::TestCase
        def serialize(contact, kind: :emergency, dfn: 1)
          RelatedPersonContactSerializer.call(dfn: dfn, kind: kind, contact: contact)
        end

        test "nothing on file is nil" do
          assert_nil serialize({})
          assert_nil serialize(nil)
        end

        test "ids are hyphenated per kind" do
          assert_equal "7-emergency-contact", serialize({ name: "TESTCONTACT,ALEX" }, dfn: 7)[:id]
          assert_equal "7-next-of-kin", serialize({ name: "TESTCONTACT,ALEX" }, kind: :next_of_kin, dfn: 7)[:id]
        end

        test "relationship codes per kind" do
          codings = [ :emergency, :next_of_kin ].map do |kind|
            serialize({ name: "TESTCONTACT,ALEX" }, kind: kind).dig(:relationship, 0, :coding, 0).values_at(:code, :display)
          end
          assert_equal [ [ "C", "Emergency Contact" ], [ "N", "Next-of-Kin" ] ], codings
        end

        test "names split on the comma; nothing is invented" do
          assert_equal [ { family: "TESTCONTACT", given: %w[ALEX QUINN], text: "TESTCONTACT,ALEX QUINN" } ],
                       serialize({ name: "TESTCONTACT,ALEX QUINN" })[:name]
          assert_equal [ { text: "TESTCONTACT" } ], serialize({ name: "TESTCONTACT" })[:name]
          assert_equal [ { given: [ "ALEX" ], text: ",ALEX" } ], serialize({ name: ",ALEX" })[:name]
          assert_equal [ { family: "TESTCONTACT", text: "TESTCONTACT," } ], serialize({ name: "TESTCONTACT," })[:name]
        end

        test "relationship text is carried without a coding" do
          resource = serialize({ name: "TESTCONTACT,ALEX", relationship: { ien: 22, name: "SPOUSE" },
                                 other_relationship: "FRIEND" })
          assert_equal [ { text: "SPOUSE" }, { text: "FRIEND" } ], resource[:relationship].drop(1)
        end

        test "repeated relationship text appears once" do
          resource = serialize({ name: "TESTCONTACT,ALEX", relationship: { ien: 22, name: "SPOUSE" },
                                 other_relationship: "SPOUSE" })
          assert_equal [ { text: "SPOUSE" } ], resource[:relationship].drop(1)
        end

        test "the plain phone records no use" do
          resource = serialize({ name: "TESTCONTACT,ALEX", phone: "555-555-0100", phone_work: "555-555-0101" })
          assert_equal [ { system: "phone", value: "555-555-0100" },
                         { system: "phone", value: "555-555-0101", use: "work" } ], resource[:telecom]
        end

        test "telecom and address carry only what is on file" do
          resource = serialize({ name: "TESTCONTACT,ALEX", phone: "", phone_work: "555-555-0101",
                                 address_line1: "1 TEST ST", address_line2: "", city: "TESTVILLE", state: nil, zip: "" })
          assert_equal [ { system: "phone", value: "555-555-0101", use: "work" } ], resource[:telecom]
          assert_equal [ { line: [ "1 TEST ST" ], city: "TESTVILLE" } ], resource[:address]
        end

        test "no address field on file means no address key, and no blanks anywhere" do
          resource = serialize({ name: "TESTCONTACT,ALEX", address_line1: "", city: "", state: nil, zip: "" })
          refute resource.key?(:address)
          refute resource.key?(:telecom)
        end
      end
    end
  end
end
