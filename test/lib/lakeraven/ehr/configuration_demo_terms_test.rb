# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # The demo terms page's wording and links are deployment settings (#1306),
    # read from ENV when the configuration is built. There is no built-in URL.
    class ConfigurationDemoTermsTest < ActiveSupport::TestCase
      ENV_NAMES = %w[DEMO_TERMS_KIND DEMO_TERMS_URL DEMO_FEEDBACK_URL].freeze
      BAD_URLS = [ "javascript:alert(1)", "ftp://example.test/x", "/relative", "example.test", "", "https://", "https://user:pw@terms.example.test/", "https://terms.example.test@other.example.test/", "data:text/html,hi", "//other.example.test/x" ].freeze

      setup do
        @env_was = ENV_NAMES.to_h { |n| [ n, ENV[n] ] }
      end

      teardown do
        @env_was.each { |n, v| v.nil? ? ENV.delete(n) : ENV[n] = v }
        Lakeraven::EHR.reset_configuration!
      end

      def configuration_with(env = {})
        ENV_NAMES.each { |n| ENV.delete(n) }
        env.each { |n, v| ENV[n] = v }
        Lakeraven::EHR::Configuration.new
      end

      test "defaults are all nil" do
        c = configuration_with
        assert_nil c.demo_terms_kind
        assert_nil c.demo_terms_url
        assert_nil c.demo_feedback_url
      end

      test "no default names an outside repository" do
        c = configuration_with
        [ c.demo_terms_kind, c.demo_terms_url, c.demo_feedback_url ].each do |v|
          %w[github.com afomi openrpms].each { |bad| assert_not_includes v.to_s, bad }
        end
      end

      test "DEMO_TERMS_KIND accepts exactly public or reviewer" do
        assert_equal "public", configuration_with("DEMO_TERMS_KIND" => "public").demo_terms_kind
        assert_equal "reviewer", configuration_with("DEMO_TERMS_KIND" => "reviewer").demo_terms_kind
      end

      test "DEMO_TERMS_KIND of any other value is nil" do
        [ "", "Public", "private", " public", "public ", "REVIEWER" ].each do |value|
          assert_nil configuration_with("DEMO_TERMS_KIND" => value).demo_terms_kind, value.inspect
        end
      end

      test "the kind writer drops an unknown value" do
        c = configuration_with
        c.demo_terms_kind = "reviewer"
        assert_equal "reviewer", c.demo_terms_kind
        c.demo_terms_kind = "secret"
        assert_nil c.demo_terms_kind
      end

      test "URLs are read from the environment when absolute http or https" do
        c = configuration_with("DEMO_TERMS_URL" => "https://terms.example.test/x",
                               "DEMO_FEEDBACK_URL" => "http://feedback.example.org/y")
        assert_equal "https://terms.example.test/x", c.demo_terms_url
        assert_equal "http://feedback.example.org/y", c.demo_feedback_url
      end

      test "URLs from the environment that are not absolute http or https are nil" do
        BAD_URLS.each do |value|
          c = configuration_with("DEMO_TERMS_URL" => value, "DEMO_FEEDBACK_URL" => value)
          assert_nil c.demo_terms_url, "terms #{value.inspect}"
          assert_nil c.demo_feedback_url, "feedback #{value.inspect}"
        end
      end

      test "the URL writers apply the same check" do
        c = configuration_with
        c.demo_terms_url = "https://terms.example.test/x"
        c.demo_feedback_url = "https://feedback.example.test/y"
        assert_equal "https://terms.example.test/x", c.demo_terms_url
        assert_equal "https://feedback.example.test/y", c.demo_feedback_url
        BAD_URLS.each do |value|
          c.demo_terms_url = value
          c.demo_feedback_url = value
          assert_nil c.demo_terms_url, "terms #{value.inspect}"
          assert_nil c.demo_feedback_url, "feedback #{value.inspect}"
          c.demo_terms_url = "https://terms.example.test/x"
          c.demo_feedback_url = "https://feedback.example.test/y"
        end
      end
    end
  end
end
