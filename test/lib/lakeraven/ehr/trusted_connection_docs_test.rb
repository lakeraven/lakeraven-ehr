# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class TrustedConnectionDocsTest < ActiveSupport::TestCase
      DOC = File.expand_path("../../../../docs/trusted-connection.md", __dir__)

      IPV4_LITERAL = /(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])/

      def doc
        assert File.exist?(DOC), "expected #{DOC} to exist"
        File.read(DOC)
      end

      test "names the certification criterion and the minimum TLS version" do
        text = doc
        assert_includes text, "170.315(d)(9)"
        assert_includes text, "TLS 1.2"
      end

      test "covers the UI, FHIR API and bulk export endpoint families" do
        text = doc
        assert_includes text, "/lakeraven-ehr/"
        assert_includes text, "/lakeraven-ehr/metadata"
        assert_includes text, "/lakeraven-ehr/Patient"
        assert_includes text, "/lakeraven-ehr/exports"
        assert_not_includes text, "/lakeraven-ehr/fhir"
      end

      test "has a deployment checklist that covers HSTS and the check task" do
        text = doc
        assert_match(/^#+\s*Deployment checklist/i, text)
        assert_includes text, "HSTS"
        assert_includes text, "lakeraven_ehr:trusted_connection:check"
      end

      test "has an evidence section" do
        assert_match(/^#+\s*Evidence/, doc)
      end

      test "uses placeholders rather than real IPv4 addresses" do
        literals = doc.scan(IPV4_LITERAL).uniq - [ "127.0.0.1" ]
        assert_empty literals, "expected placeholders only, found #{literals.inspect}"
      end
    end
  end
end
