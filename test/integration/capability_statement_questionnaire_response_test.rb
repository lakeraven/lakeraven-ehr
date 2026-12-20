# frozen_string_literal: true

require "test_helper"

# QuestionnaireResponse (#1021) is declared in the CapabilityStatement:
# read and search-type, the `patient` reference search, and the US Core
# profile it is served under.
class CapabilityStatementQuestionnaireResponseTest < ActionDispatch::IntegrationTest
  METADATA = "/lakeraven-ehr/metadata"
  US_CORE_QR = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-questionnaireresponse"

  setup do
    get METADATA
    assert_response :ok
    @resource = JSON.parse(response.body).dig("rest", 0, "resource").to_a.find { |r| r["type"] == "QuestionnaireResponse" }
  end

  test "QuestionnaireResponse is declared" do
    assert @resource, "QuestionnaireResponse is not declared in the CapabilityStatement"
  end

  test "QuestionnaireResponse declares read and search-type" do
    assert @resource, "QuestionnaireResponse is not declared in the CapabilityStatement"
    assert_equal %w[read search-type], @resource["interaction"].map { |i| i["code"] }.sort
  end

  test "QuestionnaireResponse declares the patient reference search parameter" do
    assert @resource, "QuestionnaireResponse is not declared in the CapabilityStatement"
    param = Array(@resource["searchParam"]).find { |p| p["name"] == "patient" }
    assert param, "no patient search parameter declared"
    assert_equal "reference", param["type"]
  end

  test "QuestionnaireResponse declares the US Core profile" do
    assert @resource, "QuestionnaireResponse is not declared in the CapabilityStatement"
    assert_includes Array(@resource["supportedProfile"]), US_CORE_QR
  end
end
