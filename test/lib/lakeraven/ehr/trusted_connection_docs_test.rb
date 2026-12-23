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

      test "the TLS 1.1 refusal step lowers the client's security level" do
        assert_includes doc, "SECLEVEL=0"
      end

      test "names the load balancer obligation and the secure cookies finding" do
        text = doc
        assert_includes text, "cleartext_refusal_at_load_balancer"
        assert_includes text, "secure_cookies_off"
      end

      test "covers the SMART OAuth endpoints" do
        assert_includes doc, "/lakeraven-ehr/oauth"
      end

      test "does not claim the engine enforces the host's exclude" do
        assert_not_includes doc, "Only `/up` is exempt"
      end

      test "names the only accepted exclude and the HSTS override finding" do
        text = doc
        assert_includes text, "HEALTH_CHECK_EXCLUDE"
        assert_includes text, "hsts_overridden"
      end

      test "does not claim the check probes every route" do
        assert_not_includes doc, "probes every route"
      end

      test "has a TLS 1.0 refusal step" do
        assert_includes doc, "-tls1 "
      end

      test "probes the bulk export kickoff with a POST" do
        assert_includes doc, "-X POST"
        assert_match %r{-X POST\s+\S*/lakeraven-ehr/exports\b}, doc
      end

      test "names the forwarded proto obligation and the header the load balancer must set" do
        text = doc
        assert_includes text, "forwarded_proto_set_by_load_balancer"
        assert_includes text, "X-Forwarded-Proto"
      end

      test "the forwarded proto obligation row names X-Forwarded-Scheme beside X-Forwarded-Proto and X-Forwarded-Ssl" do
        row = doc.lines.find { |line| line.start_with?("| `forwarded_proto_set_by_load_balancer`") }

        assert row, "expected an obligation table row for forwarded_proto_set_by_load_balancer"
        assert_includes row, "X-Forwarded-Proto"
        assert_includes row, "X-Forwarded-Ssl"
        assert_includes row, "X-Forwarded-Scheme"
      end

      test "the spoofed-header probes include X-Forwarded-Scheme beside the other three" do
        probes = doc.lines.map(&:strip)

        [
          "curl -si -H 'X-Forwarded-Proto: https' http://ehr.example.org/lakeraven-ehr/login",
          "curl -si -H 'X-Forwarded-Ssl: on' http://ehr.example.org/lakeraven-ehr/login",
          "curl -si -H 'Forwarded: proto=https' http://ehr.example.org/lakeraven-ehr/login",
          "curl -si -H 'X-Forwarded-Scheme: https' http://ehr.example.org/lakeraven-ehr/login"
        ].each do |probe|
          assert_includes probes, probe, "expected the probe line: #{probe}"
        end
      end

      test "the evidence template's spoofed-headers line lists X-Forwarded-Scheme" do
        line = doc.lines.find { |l| l.start_with?("Spoofed headers:") }

        assert line, "expected a Spoofed headers: line in the evidence template"
        assert_includes line, "X-Forwarded-Proto"
        assert_includes line, "X-Forwarded-Ssl"
        assert_includes line, "X-Forwarded-Scheme"
      end

      test "names the SSL middleware order and ambiguity findings" do
        text = doc
        assert_includes text, "ssl_middleware_not_first"
        assert_includes text, "ssl_middleware_ambiguous"
      end

      test "does not claim the redirect is a 301 or 308" do
        assert_not_includes doc, "301 or 308"
      end

      test "uses placeholders rather than real IPv4 addresses" do
        literals = doc.scan(IPV4_LITERAL).uniq - [ "127.0.0.1" ]
        assert_empty literals, "expected placeholders only, found #{literals.inspect}"
      end
    end
  end
end
