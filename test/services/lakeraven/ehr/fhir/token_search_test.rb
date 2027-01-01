# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    module FHIR
      class TokenSearchTest < ActiveSupport::TestCase
        test "parse and parse_list" do
          [ nil, "", "|" ].each { |t| assert_nil TokenSearch.parse(t) }
          a, b = TokenSearch.parse_list("a,b")
          assert a.matches?(nil, "a") && b.matches?(nil, "b")
          [ "", ",a", "a,", "a,,b" ].each { |t| assert_nil TokenSearch.parse_list(t) }
          assert_nil TokenSearch.parse_list(1)
        end

        test "matches? forms and wrong system" do
          t = TokenSearch.parse("active")
          assert t.matches?(nil, "active") && t.matches?("http://x", "active") && !t.matches?(nil, "x")
          t = TokenSearch.parse("http://sys|code")
          assert t.matches?("http://sys", "code") && !t.matches?("http://other", "code") && !t.matches?(nil, "code")
          t = TokenSearch.parse("|code")
          assert t.matches?(nil, "code") && t.matches?("", "code") && !t.matches?("http://sys", "code")
          t = TokenSearch.parse("http://sys|")
          assert t.matches?("http://sys", "x") && !t.matches?(nil, "x")
          t = TokenSearch.parse("http://example.org/other|active")
          refute t.matches?("http://hl7.org/fhir/CodeSystem/medicationrequest-status", "active")
          refute t.matches?(nil, "active")
        end
      end
    end
  end
end
