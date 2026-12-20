# frozen_string_literal: true

require "test_helper"

# The demo terms page's wording and links are deployment settings (#1306).
class DemoTermsSettingsTest < ActionDispatch::IntegrationTest
  KEYS = %i[demo_mode demo_terms_kind demo_terms_url demo_feedback_url].freeze
  FEEDBACK = "https://feedback.example.test/demo"
  TERMS = "https://terms.example.test/reviewer"

  setup do
    Lakeraven::EHR::LoginThrottle.reset!
    config = Lakeraven::EHR.configuration
    @was = KEYS.to_h { |k| [ k, config.respond_to?(k) ? config.public_send(k) : nil ] }
    config.demo_mode = true
    set_terms(kind: nil, feedback: nil, terms: nil)
  end

  teardown do
    config = Lakeraven::EHR.configuration
    config.demo_mode = @was[:demo_mode]
    config.demo_terms_kind = @was[:demo_terms_kind] if config.respond_to?(:demo_terms_kind=)
    config.demo_terms_url = @was[:demo_terms_url]
    config.demo_feedback_url = @was[:demo_feedback_url]
  end

  test "defaults name no outside repository and offer no links" do
    get "/lakeraven-ehr/login"
    assert_response :success
    assert_select "h1", text: "Before you sign in"
    text = css_select(".card").text
    [ "public demonstration", "reviewer", "GitHub", "published sign-in pairs" ].each do |bad|
      assert_not_includes text, bad
    end
    assert_includes text, "This is a demonstration instance."
    assert_select "#demo-terms a[href]", count: 0
    assert_select "a", text: "Read the full terms of use", count: 0
    assert_select "a", text: "Send feedback", count: 0
    %w[github.com afomi openrpms].each do |bad|
      assert_select "a[href*='#{bad}']", count: 0
    end
    assert_select "#demo-terms li", text: /Never enter real patient information/
    assert_select "#demo-terms li", text: /synthetic data only/
    assert_select "button", text: "I accept these terms"
  end

  test "a reviewer deployment describes a private reviewer instance and links only its URLs" do
    set_terms(kind: "reviewer", feedback: FEEDBACK, terms: TERMS)
    get "/lakeraven-ehr/login"
    text = css_select(".card").text
    assert_includes text, "This is a private reviewer instance."
    assert_not_includes text, "public demonstration"
    assert_not_includes text, "published sign-in pairs"
    assert_select "#demo-terms a[href='#{FEEDBACK}']", text: "Send feedback"
    assert_select "a[href='#{TERMS}']", text: "Read the full terms of use"
    external = css_select(".card a[href]").map { |a| a["href"] }.grep(%r{\Ahttps?://})
    assert_equal [ FEEDBACK, TERMS ].sort, external.sort
  end

  test "public wording appears only when configured" do
    set_terms(kind: "public", feedback: nil, terms: nil)
    get "/lakeraven-ehr/login"
    text = css_select(".card").text
    assert_includes text, "This is a public demonstration."
    assert_includes text, "published sign-in pairs"
  end

  test "only the feedback URL set shows the feedback link and no full-terms link" do
    set_terms(kind: nil, feedback: FEEDBACK, terms: nil)
    get "/lakeraven-ehr/login"
    assert_select "#demo-terms a[href='#{FEEDBACK}']", text: "Send feedback"
    assert_select "a", text: "Read the full terms of use", count: 0
  end

  test "only the terms URL set shows the full-terms link and no feedback link" do
    set_terms(kind: nil, feedback: nil, terms: TERMS)
    get "/lakeraven-ehr/login"
    assert_select "a[href='#{TERMS}']", text: "Read the full terms of use"
    assert_select "a", text: "Send feedback", count: 0
  end

  private

  def set_terms(kind:, feedback:, terms:)
    config = Lakeraven::EHR.configuration
    config.demo_terms_kind = kind if config.respond_to?(:demo_terms_kind=) || kind
    config.demo_feedback_url = feedback
    config.demo_terms_url = terms
  end
end
