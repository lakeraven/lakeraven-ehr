# frozen_string_literal: true

require "test_helper"

# The chief complaint on the chart, per visit (#1301). Record chief complaint
# files the text in V NARRATIVE TEXT on a visit; the chart reads it back
# through ChiefComplaintGateway.for_visit (RpmsRpc::ChiefComplaint.for_visit).
# A failed read is never "No chief complaint recorded". Synthetic data only.
class ChartVisitChiefComplaintsTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper
  include IhsFeatureAvailabilityTestHelper

  DFN = "4"
  CHART = "/lakeraven-ehr/patients/#{DFN}"
  SECTION = "#chart-visit-chief-complaints"
  ROW = "#{SECTION} #chart-visit-4"
  MARKER = "SECRET-BROKER-DETAIL"
  NONE = "No chief complaint recorded"
  UNREAD = "Chief complaint could not be read"
  PATIENT = { dfn: 4, name: "TESTPATIENT,SYNTHETIC", sex: "M", dob: Date.new(1975, 3, 3), ssn: "000000004", age: 51 }.freeze

  def visit(ien, datetime, location: "SYNTHETIC CLINIC A")
    { visit_ien: ien, location_ien: 9, location: location, datetime: datetime, locked: false }
  end

  def entry(text, ien: 41) = { ien: ien, author_duz: 301, author_name: "PROVIDER,TEST", text: text }

  setup do
    setup_smart_auth(scopes: "system/*.read")
    RpmsStandIn.answer(RpmsRpc::Patient, :find, 4, with: PATIENT.dup)
    with_visits([ visit(4, Time.zone.local(2026, 11, 16, 9, 30)) ])
    RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :record) { |*| flunk "opening the chart must not record a chief complaint" }
  end

  teardown do
    teardown_smart_auth
    teardown_restricted_backend
  end

  # -- The issue's three scenarios ----------------------------------------------

  test "a recorded chief complaint is shown on its visit, read through ChiefComplaint.for_visit" do
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_response :ok
    assert_select SECTION, count: 1
    assert_select "#{SECTION} h2", text: /Chief complaints by visit/
    assert_select ROW, text: /Cough for three days/
    assert_select ROW, text: /SYNTHETIC CLINIC A/
    assert_select ROW, { text: /#{NONE}|#{UNREAD}/, count: 0 }
    assert_equal [ "4" ], for_visit_iens
  end

  test "a visit with none says No chief complaint recorded" do
    answer_for_visit(4, [])
    get_chart
    assert_response :ok
    assert_select ROW, text: /#{NONE}/
    assert_select ROW, { text: /#{UNREAD}/, count: 0 }
  end

  test "a failed read is not none recorded, and the rest of the chart still renders" do
    RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 4) { |*| raise RpmsRpc::Client::RpcError, MARKER }
    log = capture_log { get_chart }
    assert_response :ok
    assert_select ROW, text: /#{UNREAD}/
    assert_select ROW, { text: /#{NONE}/, count: 0 }
    assert_select "#chart-problems", count: 1
    assert_select "#chart-encounters", count: 1
    refute_includes response.body, MARKER, "the exception message never reaches the page"
    assert_includes log, "RpmsRpc::Client::RpcError", "the failure is logged by class"
    refute_includes log, MARKER, "the exception message is never logged"
  end

  # -- The cell ------------------------------------------------------------------

  test "recorded text is HTML-escaped" do
    answer_for_visit(4, [ entry("<b>Cough</b> & fever") ])
    get_chart
    assert_select ROW, text: /<b>Cough<\/b> & fever/
    assert_select "#{ROW} b", count: 0
    assert_includes response.body, "&lt;b&gt;Cough&lt;/b&gt; &amp; fever"
  end

  test "every recorded entry is shown" do
    answer_for_visit(4, [ entry("Cough for three days"), entry("Sore throat since yesterday", ien: 42) ])
    get_chart
    assert_select ROW, text: /Cough for three days/
    assert_select ROW, text: /Sore throat since yesterday/
  end

  [ [ "a String", "Cough for three days" ], [ "nil", nil ], [ "a Hash", { text: "Cough" } ],
    [ "entries without String text", [ { ien: 41, text: nil } ] ] ].each do |label, returned|
    test "a read returning #{label} is could not be read, never none recorded" do
      answer_for_visit(4, returned)
      get_chart
      assert_response :ok
      assert_select ROW, text: /#{UNREAD}/
      assert_select ROW, { text: /#{NONE}/, count: 0 }
    end
  end

  test "one visit's failed read does not affect another visit's text" do
    with_visits([ visit(5, Time.zone.local(2026, 12, 1, 8, 0), location: "SYNTHETIC CLINIC B"),
                  visit(4, Time.zone.local(2026, 11, 16, 9, 30)) ])
    RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 5) { |*| raise RpmsRpc::Client::RpcError, MARKER }
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_select "#{SECTION} #chart-visit-5", text: /#{UNREAD}/
    assert_select ROW, text: /Cough for three days/
    assert_select ROW, { text: /#{UNREAD}/, count: 0 }
  end

  # -- The section's own states -------------------------------------------------

  test "a failed visits read says so and reads no chief complaint" do
    RpmsStandIn.answer(Lakeraven::EHR::EncounterGateway, :visits, DFN) { |*| raise RpmsRpc::Client::RpcError, MARKER }
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_response :ok
    assert_select SECTION, text: /Visits could not be read\./
    assert_empty for_visit_iens
    assert_select "#chart-problems", count: 1
    refute_includes response.body, MARKER
  end

  test "no visits says No visits recorded." do
    with_visits([])
    get_chart
    assert_response :ok
    assert_select SECTION, text: /No visits recorded\./
    assert_empty for_visit_iens
  end

  test "a token that cannot read Encounter is told visits are not included, and nothing is read" do
    teardown_smart_auth
    setup_smart_auth(scopes: "system/Patient.read system/Condition.read")
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_response :ok
    assert_select SECTION, text: /Visits are not included for this access\./
    assert_empty RpmsStandIn.calls(Lakeraven::EHR::EncounterGateway, :visits)
    assert_empty for_visit_iens
    refute_includes response.body, "Cough for three days"
  end

  test "without pcc_screens the section is omitted and no chief complaint is read" do
    answer_for_visit(4, [ entry("Cough for three days") ])
    with_restricted_backend do
      get_chart
      assert_response :ok
      assert_select SECTION, count: 0
    end
    assert_empty for_visit_iens
  end

  test "at most the 10 newest visits are listed and read" do
    newest_first = (101..112).to_a.reverse.map { |ien| visit(ien, Time.zone.local(2026, 1, 1) + ien.days) }
    with_visits(newest_first)
    RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, with: [])
    get_chart
    assert_response :ok
    assert_select "#{SECTION} tr[id^='chart-visit-']", count: 10
    assert_select "#{SECTION} #chart-visit-102", count: 0
    assert_select "#{SECTION} #chart-visit-101", count: 0
    assert_equal (103..112).map(&:to_s).sort, for_visit_iens.sort
  end

  test "NotConfiguredError from for_visit keeps the chart's existing handling" do
    RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 4) { |*| raise RpmsRpc::NotConfiguredError, MARKER }
    get_chart
    assert_response :service_unavailable
    refute_includes response.body, UNREAD
    refute_includes response.body, MARKER
  end

  test "NotConfiguredError from the visits read keeps the chart's existing handling" do
    RpmsStandIn.answer(Lakeraven::EHR::EncounterGateway, :visits, DFN) { |*| raise RpmsRpc::NotConfiguredError, MARKER }
    get_chart
    assert_response :service_unavailable
    refute_includes response.body, "Visits could not be read."
  end

  test "the chart never records a chief complaint and the FHIR bundle reads none" do
    answer_for_visit(4, [ entry("Cough for three days") ])
    get "#{CHART}.json", headers: @headers
    assert_response :ok
    refute_includes response.body, "Cough for three days"
    assert_empty for_visit_iens
    assert_empty RpmsStandIn.calls(RpmsRpc::ChiefComplaint, :record)
  end

  # -- Amendment: fail closed on unusable rows, blank text, duplicates, typed errors --

  [ [ "a zero visit_ien", { visit_ien: 0 } ], [ "a nil visit_ien", { visit_ien: nil } ],
    [ "a String visit_ien", { visit_ien: "4" } ] ].each do |label, override|
    test "visits rows that are all unusable (#{label}) are could not be read, never no visits" do
      with_visits([ visit(4, Time.zone.local(2026, 11, 16, 9, 30)).merge(override) ])
      answer_for_visit(4, [ entry("Cough for three days") ])
      get_chart
      assert_response :ok
      assert_select SECTION, text: /Visits could not be read\./
      assert_select SECTION, { text: /No visits recorded\./, count: 0 }
      assert_select "#{SECTION} tr[id^='chart-visit-']", count: 0
      assert_empty for_visit_iens
    end
  end

  test "visits rows that are not Hashes are could not be read, never no visits" do
    with_visits([ "4^SYNTHETIC CLINIC A", nil ])
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_response :ok
    assert_select SECTION, text: /Visits could not be read\./
    assert_select SECTION, { text: /No visits recorded\./, count: 0 }
    assert_empty for_visit_iens
  end

  [ [ "[nil]", [ nil ] ], [ "[false]", [ false ] ], [ "[nil, false]", [ nil, false ] ] ].each do |label, rows|
    test "a visits answer of only falsy rows (#{label}) is could not be read, never no visits" do
      with_visits(rows)
      answer_for_visit(4, [ entry("Cough for three days") ])
      get_chart
      assert_response :ok
      assert_select SECTION, text: /Visits could not be read\./
      assert_select SECTION, { text: /No visits recorded\./, count: 0 }
      assert_select "#{SECTION} tr[id^='chart-visit-']", count: 0
      assert_empty for_visit_iens
    end
  end

  [ [ "[nil]", [ nil ] ], [ "[false]", [ false ] ] ].each do |label, returned|
    test "a chief complaint answer of only a falsy entry (#{label}) is could not be read, never none" do
      answer_for_visit(4, returned)
      get_chart
      assert_response :ok
      assert_select ROW, text: /#{UNREAD}/
      assert_select ROW, { text: /#{NONE}/, count: 0 }
    end
  end

  test "usable visit rows alongside unusable ones are still listed, and only those" do
    with_visits([ visit(0, Time.zone.local(2026, 12, 2, 8, 0)), "garbage",
                  visit("5", Time.zone.local(2026, 12, 1, 8, 0)),
                  visit(4, Time.zone.local(2026, 11, 16, 9, 30)) ])
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_response :ok
    assert_select "#{SECTION} tr[id^='chart-visit-']", count: 1
    assert_select ROW, text: /Cough for three days/
    assert_select SECTION, { text: /Visits could not be read\.|No visits recorded\./, count: 0 }
    assert_equal [ "4" ], for_visit_iens
  end

  [ [ "empty", "" ], [ "whitespace-only", "  \t " ] ].each do |label, blank|
    test "an entry with #{label} text is could not be read, not blank and not none" do
      answer_for_visit(4, [ entry(blank) ])
      get_chart
      assert_response :ok
      assert_select ROW, text: /#{UNREAD}/
      assert_select ROW, { text: /#{NONE}/, count: 0 }
    end
  end

  test "one good entry and one blank entry fail closed for that visit" do
    answer_for_visit(4, [ entry("Cough for three days"), entry(" ", ien: 42) ])
    get_chart
    assert_response :ok
    assert_select ROW, text: /#{UNREAD}/
    assert_select ROW, { text: /#{NONE}/, count: 0 }
  end

  test "a duplicated visit row is listed once and read once" do
    with_visits([ visit(4, Time.zone.local(2026, 11, 16, 9, 30)), visit(4, Time.zone.local(2026, 11, 16, 9, 30)) ])
    answer_for_visit(4, [ entry("Cough for three days") ])
    get_chart
    assert_response :ok
    assert_select ROW, count: 1
    assert_equal [ "4" ], for_visit_iens
  end

  [ RpmsRpc::Client::RpcNotAvailableError, RpmsRpc::Client::RpcRefusedError ].each do |error_class|
    test "#{error_class.name.demodulize} from for_visit is could not be read, never none" do
      RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, 4) { |*| raise error_class, MARKER }
      get_chart
      assert_response :ok
      assert_select ROW, text: /#{UNREAD}/
      assert_select ROW, { text: /#{NONE}/, count: 0 }
      refute_includes response.body, MARKER
    end
  end

  private

  def get_chart = get(CHART, headers: @headers)

  def with_visits(rows) = RpmsStandIn.answer(Lakeraven::EHR::EncounterGateway, :visits, DFN, with: rows)

  def answer_for_visit(ien, returned) = RpmsStandIn.answer(RpmsRpc::ChiefComplaint, :for_visit, ien, with: returned)

  def for_visit_iens = RpmsStandIn.calls(RpmsRpc::ChiefComplaint, :for_visit).map { |c| c[:args].first.to_s }

  def capture_log
    io = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    yield
    io.string
  ensure
    Rails.logger = original
  end
end
