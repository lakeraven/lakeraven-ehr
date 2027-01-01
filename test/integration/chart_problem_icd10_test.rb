# frozen_string_literal: true

require "test_helper"
require_relative "../dummy/lib/lakeraven_demo_seeds"

# The chart's problem list shows each problem's ICD-10 code (#1305).
#
# On RPMS, ORQQPL LIST (RpmsRpc::Problem.for_patient) answers every problem
# with no ICD-10 code ("Invalid Code (not found in the ICD-9-CM system)"),
# while BGOPROB GET (RpmsRpc::Problem.integrated) answers the same problems,
# keyed by the same IEN, with the code. The stand-in answers both reads as the
# RPMS twin did for DFN 4 (synthetic rows).
#
# The ICD-10 cell is never blank: the code, "Not coded" when RPMS holds none,
# or "Could not be read" when the code read failed. The HTML chart is built
# from the filtered FHIR bundle, so the cell also proves the bundle path
# (ChartsController#condition_from_fhir) carries the distinction.
class ChartProblemIcd10Test < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  DFN = "4"

  # As the gem returns ORQQPL LIST on the RPMS twin: no code on any row.
  ORQQPL_ROWS = [
    { ien: "4", icd_code: nil, description: "Type 2 diabetes mellitus", status: "A", inactive_icd: true },
    { ien: "5", icd_code: nil, description: "Essential hypertension", status: "A", inactive_icd: true },
    { ien: "6", icd_code: nil, description: "Chest wall pain", status: "A", inactive_icd: true }
  ].freeze

  setup do
    @original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
    RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, DFN, with: ORQQPL_ROWS.map(&:dup))
    setup_smart_auth(scopes: "system/*.read")
  end

  teardown do
    teardown_smart_auth
    RpmsRpc.configure { |c| c.client = @original_client }
  end

  test "the ICD-10 column shows the code the integrated read holds for a problem" do
    answer_integrated([ integrated(4, "E11.9", "Type 2 diabetes mellitus"),
                        integrated(5, "I10.", "Essential hypertension"),
                        integrated(6, "R07.89", "Chest wall pain") ])

    cells = problem_icd_cells

    assert_equal "E11.9", cells["Type 2 diabetes mellitus"]
    assert_equal "I10", cells["Essential hypertension"], "RPMS's trailing category dot is not shown"
    assert_equal "R07.89", cells["Chest wall pain"]
  end

  test "the ICD-10 column says Not coded for a problem RPMS holds no code for" do
    answer_integrated([ integrated(4, "E11.9", "Type 2 diabetes mellitus"),
                        integrated(5, "", "Essential hypertension"),
                        integrated(6, "R07.89", "Chest wall pain") ])

    cells = problem_icd_cells

    assert_equal "Not coded", cells["Essential hypertension"]
    assert_equal "E11.9", cells["Type 2 diabetes mellitus"]
  end

  test "the ICD-10 column says Could not be read when the code read fails" do
    RpmsStandIn.answer(RpmsRpc::Problem, :integrated) { |*, **| raise RpmsRpc::Client::RpcError, "BGOPROB GET failed" }

    cells = problem_icd_cells

    assert_equal 3, cells.length, "a failed code read does not fail the problem list"
    cells.each do |problem, icd|
      assert_equal "Could not be read", icd, "#{problem}: a failed read is not 'Not coded'"
    end
    assert_select "#chart-problems", text: /could not be loaded/i, count: 0
  end

  test "the ICD-10 column says Could not be read for a problem the integrated read does not list" do
    answer_integrated([ integrated(4, "E11.9", "Type 2 diabetes mellitus") ])

    cells = problem_icd_cells

    assert_equal "E11.9", cells["Type 2 diabetes mellitus"]
    assert_equal "Could not be read", cells["Essential hypertension"]
    assert_equal "Could not be read", cells["Chest wall pain"]
  end

  test "no ICD-10 cell is blank" do
    answer_integrated([ integrated(4, "E11.9", "Type 2 diabetes mellitus"),
                        integrated(5, "", "Essential hypertension") ])

    problem_icd_cells.each do |problem, icd|
      refute icd.blank?, "#{problem} has a blank ICD-10 cell"
    end
  end

  test "the FHIR bundle marks an unreadable code with a data-absent-reason and a not-coded one without" do
    answer_integrated([ integrated(4, "E11.9", "Type 2 diabetes mellitus"),
                        integrated(5, "", "Essential hypertension") ])

    get "/lakeraven-ehr/patients/#{DFN}", headers: @headers.merge("Accept" => "application/fhir+json")
    assert_response :ok

    conditions = JSON.parse(response.body).fetch("entry", [])
                     .map { |entry| entry["resource"] }
                     .select { |resource| resource["resourceType"] == "Condition" && resource["id"] !~ /\Apov-/ }
                     .to_h { |resource| [ resource.dig("code", "text"), resource["code"] ] }

    assert_equal "E11.9", conditions.dig("Type 2 diabetes mellitus", "coding", 0, "code")
    assert_nil conditions.dig("Essential hypertension", "coding")
    assert_nil conditions.dig("Essential hypertension", "extension"), "not coded is not unreadable"
    assert_nil conditions.dig("Chest wall pain", "coding")
    assert_equal [ { "url" => "http://hl7.org/fhir/StructureDefinition/data-absent-reason", "valueCode" => "unknown" } ],
                 conditions.dig("Chest wall pain", "extension")
  end

  private

  def answer_integrated(rows)
    RpmsStandIn.answer(RpmsRpc::Problem, :integrated) { |*, **| rows.map(&:dup) }
  end

  # As RpmsRpc::Problem.integrated returns a row: an Integer IEN.
  def integrated(ien, code, narrative)
    { ien: ien, narrative: "#{narrative} | ", icd_code: code, status: "CHRONIC" }
  end

  # { problem text => ICD-10 cell text } from the chart's problem table.
  def problem_icd_cells
    get "/lakeraven-ehr/patients/#{DFN}", headers: @headers
    assert_response :ok
    assert_select "#chart-problems-table", count: 1

    css_select("#chart-problems-table tbody tr").to_h do |tr|
      cells = tr.css("td")
      [ cells[0].text.strip, cells[1].text.strip ]
    end
  end
end
