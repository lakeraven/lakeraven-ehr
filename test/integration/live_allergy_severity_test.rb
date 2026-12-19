# frozen_string_literal: true

require "test_helper"
require_relative "../support/live_visit_helper"

# Live (#1303): RPMS files severity only for an observed reaction. GMRAGUI1
# (line 133) makes the ADVERSE REACTION REPORTING (#120.85) entry, which holds
# SEVERITY, only when GMRAOBHX is "o"; a historical entry's severity is dropped.
# So on a real RPMS the nurse persona records an OBSERVED allergy with a
# severity through the app, and it is read back from RPMS; a historical one
# posted with a severity is refused and nothing is filed. It WRITES, so it runs
# only against a throwaway container and only when asked twice:
#
#   LIVE_RPMS=1 LIVE_RPMS_WRITES=1 VISTA_BROKER=cia VISTA_RPC_HOST=127.0.0.1 VISTA_RPC_PORT=9100 \
#   LIVE_RPMS_ACCESS=PRN123 LIVE_RPMS_VERIFY='PRN123!!' \
#   bin/rails test test/integration/live_allergy_severity_test.rb
class LiveAllergySeverityTest < ActionDispatch::IntegrationTest
  include LiveVisitHelper

  PATIENT = 4 # synthetic demo patient
  MODERATE = "2"
  ADVERSE_REACTION_FILE = "120.85"
  # ADVERSE REACTION REPORTING (#120.85) on the pinned build (rpms-rpc's
  # test/live/allergy_write_live_test.rb): .02 PATIENT, .03 RELATED REACTION,
  # 14.5 SEVERITY; entries indexed on the #120.8 IEN by the "C" cross-reference.
  ADVERSE_PATIENT_FIELD = ".02"
  ADVERSE_RELATED_REACTION_FIELD = ".03"
  ADVERSE_SEVERITY_FIELD = "14.5"

  setup do
    skip "live writes: set LIVE_RPMS=1 and LIVE_RPMS_WRITES=1 against a throwaway container" unless live_writes?
    @forgery_was = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  teardown do
    next unless live_writes?

    ActionController::Base.allow_forgery_protection = @forgery_was
    LiveRpmsSession.sign_on!
  end

  test "S-1303 an observed allergy's severity is filed, and RPMS reads it back" do
    agent_choice = unused_allergen_choice
    agent = agent_choice.split("^", 2).last

    get "/lakeraven-ehr/patients/#{PATIENT}/allergies/new", params: { allergy: { observed_or_historical: "o" } }
    assert_response :ok
    assert_select "select[name='allergy[severity]']:not([disabled])", { count: 1 }, "Observed offers severity"
    assert_select "input[name='allergy[reaction_on]']:not([disabled])", { count: 1 }, "Observed offers reaction date"

    entered = Lakeraven::EHR::SiteTime.now - 3600
    reaction_day = Lakeraven::EHR::SiteTime.today - 1
    post "/lakeraven-ehr/patients/#{PATIENT}/allergies", params: { authenticity_token: csrf, allergy: {
      agent_choice: agent_choice, type: "D", nature: "A", observed_or_historical: "o",
      originated_on: entered.strftime("%Y-%m-%dT%H:%M"), reaction_on: reaction_day.iso8601,
      severity: MODERATE
    } }
    assert_response :redirect, css_select("[role='alert']").map(&:text).join(" ").squish
    follow_redirect!
    assert_match "Allergy recorded.", response.body

    LiveRpmsSession.sign_on!
    row = ciav { RpmsRpc::Allergy.for_patient(PATIENT) }.find { |r| r[:allergen].to_s.casecmp?(agent) }
    flunk "ORQQAL LIST for #{PATIENT} lists no #{agent}" unless row
    warn "[live #1303] ORQQAL LIST row: #{row.inspect}"
    assert_match(/MODERATE/i, row[:severity].to_s, "ORQQAL LIST reads the severity back (not \"Not recorded\")")
    assert_equal MODERATE, adverse_reaction_severity(row[:ien]), "SEVERITY on ADVERSE REACTION REPORTING (#120.85)"
  end

  test "S-1303 a historical allergy posted with a severity is refused and nothing is filed" do
    agent_choice = unused_allergen_choice
    agent = agent_choice.split("^", 2).last

    get "/lakeraven-ehr/patients/#{PATIENT}/allergies/new", params: { allergy: { observed_or_historical: "h" } }
    assert_response :ok
    assert_select "select[name='allergy[severity]'][disabled]", { count: 1 }, "Historical offers no severity"
    assert_select "input[name='allergy[reaction_on]'][disabled]", { count: 1 }, "Historical offers no reaction date"

    entered = Lakeraven::EHR::SiteTime.now - 3600
    post "/lakeraven-ehr/patients/#{PATIENT}/allergies", params: { authenticity_token: csrf, allergy: {
      agent_choice: agent_choice, type: "D", nature: "A", observed_or_historical: "h",
      originated_on: entered.strftime("%Y-%m-%dT%H:%M"), severity: MODERATE
    } }
    assert_response :unprocessable_entity
    assert_match(/only to an observed reaction/i, css_select("#allergy-failure").map(&:text).join(" "))

    LiveRpmsSession.sign_on!
    filed = ciav { RpmsRpc::Allergy.for_patient(PATIENT) }.select { |r| r[:allergen].to_s.casecmp?(agent) }
    assert_empty filed, "no #{agent} entry was filed for #{PATIENT}"
  end

  private

  # SEVERITY (internal code) on the one #120.85 entry whose RELATED REACTION
  # is this #120.8 IEN. PART on "C" is a prefix match (IEN 12 hits 120-129),
  # so each candidate's RELATED REACTION is checked.
  def adverse_reaction_severity(allergy_ien)
    listed = ciav do
      RpmsRpc::DdrFileman.lister(file: ADVERSE_REACTION_FILE, fields: "@", flags: "IP", xref: "C", part: allergy_ien.to_s)
    end
    flunk "DDR LISTER on #120.85 gave no reply" if listed.nil?
    flunk "DDR LISTER on #120.85 answered an error" if listed[:error]

    fields = [ ADVERSE_PATIENT_FIELD, ADVERSE_RELATED_REACTION_FIELD, ADVERSE_SEVERITY_FIELD ].join(";")
    entries = listed[:entries].filter_map do |entry|
      read = ciav { RpmsRpc::DdrFileman.gets_entry(file: ADVERSE_REACTION_FILE, iens: "#{entry[:ien]},", fields: fields, flags: "IE") }
      read[:fields] if read && read[:fields].dig(ADVERSE_RELATED_REACTION_FIELD, :internal).to_s == allergy_ien.to_s
    end
    warn "[live #1303] #120.85 for #120.8 #{allergy_ien}: #{entries.inspect}"
    flunk "no #120.85 entry for #120.8 #{allergy_ien} (an observed save makes one)" if entries.empty?
    flunk "#{entries.size} #120.85 entries for #120.8 #{allergy_ien}" if entries.size > 1

    assert_equal PATIENT.to_s, entries.first.dig(ADVERSE_PATIENT_FIELD, :internal).to_s, "PATIENT on #120.85"
    entries.first.dig(ADVERSE_SEVERITY_FIELD, :internal).to_s
  end

  # A match from the form's own allergen search that the patient has no
  # entry for yet, through the app, signed in as the nurse (PROFILE,RN) with
  # the chart open.
  def unused_allergen_choice
    LiveRpmsSession.sign_on!
    on_file = ciav { RpmsRpc::Allergy.for_patient(PATIENT) }.map { |r| r[:allergen].to_s.upcase }
    sign_in("PRN123", "PRN123!!")
    open_chart(PATIENT)
    %w[AMOXICILLIN AMPICILLIN CEPHALEXIN DOXYCYCLINE ERYTHROMYCIN TETRACYCLINE].each do |text|
      get "/lakeraven-ehr/patients/#{PATIENT}/allergies/new", params: { allergen_search: text }
      assert_response :ok
      choice = css_select("input[type=radio][name='allergy[agent_choice]']").map { |i| i["value"] }
                 .find { |value| value.include?(";PSNDF(50.6,^") && !on_file.include?(value.split("^", 2).last.upcase) }
      return choice if choice
    end
    flunk "no allergen from the form's search that #{PATIENT} does not already have"
  end
end
