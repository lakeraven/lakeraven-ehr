# frozen_string_literal: true

require "test_helper"
require_relative "../dummy/lib/lakeraven_demo_seeds"

# The synthetic demo seed carries valid FY2027 ICD-10-CM codes on its problem
# list (#1305), and answers the IHS integrated problem read the engine takes
# each problem's code from, as RPMS does.
#
# N18.3 is a category header in FY2027 ICD-10-CM, not a valid code; CKD stage
# 3 is coded N18.30 (unspecified), N18.31 (3a) or N18.32 (3b). E11.9 and I10
# are valid codes.
class DemoSeedProblemIcd10Test < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  # DEMOPATIENT,IRENE: type 2 diabetes, hypertension and CKD stage 3.
  CLUSTER_DFN = 7
  EXPECTED = {
    "Type 2 diabetes mellitus" => "E11.9",
    "Essential hypertension" => "I10",
    "Chronic kidney disease, stage 3" => "N18.30"
  }.freeze

  setup do
    @original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
  end

  teardown do
    RpmsRpc.configure { |c| c.client = @original_client }
  end

  test "every CKD stage 3 problem in the demo panel carries N18.30" do
    ckd = LakeravenDemoSeeds::PANEL.flat_map { |p| p[:problems] }
                                   .select { |problem| problem[:description].match?(/chronic kidney disease, stage 3/i) }

    refute_empty ckd
    ckd.each do |problem|
      assert_equal "N18.30", problem[:icd_code], "#{problem[:description]} (ien #{problem[:ien]})"
    end
  end

  test "the demo seed answers the integrated problem read for every seeded patient, coded by IEN" do
    seeded = { 1 => nil }.merge(LakeravenDemoSeeds::PANEL.to_h { |p| [ p[:dfn], p[:problems] ] })

    seeded.each do |dfn, problems|
      listed = RpmsRpc::Problem.for_patient(dfn.to_s)
      integrated = RpmsRpc::Problem.integrated(dfn.to_s, statuses: "ASEORIP")

      assert_kind_of Array, integrated, "DFN #{dfn}"
      codes = integrated.to_h { |row| [ row[:ien].to_s, row[:icd_code].to_s.delete_suffix(".") ] }
      listed.each do |row|
        assert codes[row[:ien].to_s].present?,
               "DFN #{dfn}: the integrated read holds no code for problem #{row[:ien]} (#{row[:description]})"
      end
      next unless problems

      problems.each do |problem|
        assert_equal problem[:icd_code], codes[problem[:ien].to_s], "DFN #{dfn}: #{problem[:description]}"
      end
    end
  end

  test "the seeded demo chart shows a valid code for type 2 diabetes, hypertension and CKD stage 3" do
    setup_smart_auth(scopes: "system/*.read")
    get "/lakeraven-ehr/patients/#{CLUSTER_DFN}", headers: @headers
    assert_response :ok

    cells = css_select("#chart-problems-table tbody tr").to_h do |tr|
      tds = tr.css("td")
      [ tds[0].text.strip, tds[1].text.strip ]
    end

    EXPECTED.each do |problem, code|
      assert_equal code, cells[problem], problem
    end
  ensure
    teardown_smart_auth
  end
end
