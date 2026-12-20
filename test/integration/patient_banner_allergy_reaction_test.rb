# frozen_string_literal: true

require "test_helper"
require "rpms_rpc/api/allergy"
require_relative "../support/patient_banner_test_helper"

# The banner's allergy chip shows the reaction's severity in parentheses only
# when there is a severity to show. RPMS records severity only for an observed
# reaction, so a historical entry has a symptom and no severity.
class PatientBannerAllergyReactionTest < ActionDispatch::IntegrationTest
  include PatientBannerTestHelper

  MIDDOT = "\u00B7"

  setup do
    enable_forgery_protection!
    Lakeraven::EHR::AuditEvent.delete_all
  end

  teardown do
    restore_forgery_protection!
    teardown_oauth!
    Lakeraven::EHR::AuditEvent.delete_all
  end

  test "a symptom with no severity (nil) shows no parentheses" do
    chip = penicillin_chip(reaction: "RASH", severity: nil)

    assert_equal "PENICILLIN #{MIDDOT} RASH", chip_text(chip)
    assert_no_parentheses(chip)
  end

  test "a symptom with a blank severity shows no parentheses" do
    chip = penicillin_chip(reaction: "RASH", severity: "")

    assert_equal "PENICILLIN #{MIDDOT} RASH", chip_text(chip)
    assert_no_parentheses(chip)
  end

  test "a symptom with a whitespace-only severity shows no parentheses" do
    chip = penicillin_chip(reaction: "RASH", severity: "  ")

    assert_equal "PENICILLIN #{MIDDOT} RASH", chip_text(chip)
    assert_no_parentheses(chip)
  end

  test "an observed reaction keeps its severity in parentheses" do
    chip = penicillin_chip(reaction: "RASH", severity: "MODERATE")

    assert_equal "PENICILLIN #{MIDDOT} RASH (MODERATE)", chip_text(chip).sub(/\(.*?\)/) { |m| m.upcase }
  end

  test "a severe reaction keeps its severity and its red emphasis" do
    chip = penicillin_chip(reaction: "RASH", severity: "SEVERE")

    assert_equal "PENICILLIN #{MIDDOT} RASH (SEVERE)", chip_text(chip).sub(/\(.*?\)/) { |m| m.upcase }
    severity = chip.css("span").find { |n| n.text.strip.casecmp?("SEVERE") }
    assert severity, "Expected a span holding the severity"
    classes = severity["class"].to_s.split
    assert_includes classes, "font-bold"
    assert_includes classes, "text-red-700"
  end

  test "an allergy with no reaction and no severity shows just the allergen" do
    chip = penicillin_chip(reaction: nil, severity: nil)

    assert_equal "PENICILLIN", chip_text(chip)
  end

  # NOTE: the chart reaches the banner through its FHIR bundle, which
  # normalises severity to the lowercase code ("moderate"), so the page shows
  # "(moderate)" today. The severity assertions compare the text in the
  # parentheses without regard to that case; the parentheses behaviour is
  # what is pinned here.

  private

  def chip_text(chip)
    chip.text.gsub(/\s+/, " ").strip
  end

  def assert_no_parentheses(chip)
    text = chip_text(chip)
    refute_includes text, "(", "unexpected '(' in #{text.inspect}"
    refute_includes text, ")", "unexpected ')' in #{text.inspect}"
  end

  # Renders the chart banner for patient 1 with one synthetic PENICILLIN allergy
  # and returns its allergy chip.
  def penicillin_chip(reaction:, severity:)
    allergy = Lakeraven::EHR::AllergyIntolerance.new(
      ien: "pcn-1",
      patient_dfn: "1",
      allergen: "PENICILLIN",
      reaction: reaction,
      severity: severity,
      clinical_status: "active"
    )
    chip = nil

    with_demo_clinical_seeds do
      sign_in_clinician!
      open_patient_context!(1)
      setup_chart_bearer!

      with_merged_allergies_for_patient([ allergy ]) do
        get "#{MOUNT}/patients/1", headers: @chart_headers
        assert_response :ok
        doc = Nokogiri::HTML(response.body)
        chip = doc.css("#patient-banner .allergy-chip").find { |n| n.text.include?("PENICILLIN") }
      end
    end

    assert chip, "Expected a PENICILLIN .allergy-chip inside #patient-banner"
    chip
  end
end
