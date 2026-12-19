# frozen_string_literal: true

require "test_helper"

class BulkExportHttpsUrlsTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  EXPORT_TEST_PATIENT_DFN = "1"

  setup do
    setup_smart_auth(scopes: "system/*.read system/*.write")
    Lakeraven::EHR::ExportsController.reset_store!
    host! "ehr.example.org"
  end

  teardown do
    teardown_smart_auth
    Lakeraven::EHR::ExportsController.reset_store!
  end

  def kickoff_and_fetch_completed_export
    post "/lakeraven-ehr/exports",
      params: { export_type: "patient", patient_dfn: EXPORT_TEST_PATIENT_DFN },
      headers: @headers
    assert_response :accepted
    export_id = JSON.parse(response.body)["id"]

    get "/lakeraven-ehr/exports/#{export_id}", headers: @headers
    assert_response :ok
    [ export_id, JSON.parse(response.body) ]
  end

  def with_force_ssl
    original = Rails.application.config.force_ssl
    Rails.application.config.force_ssl = true
    yield
  ensure
    Rails.application.config.force_ssl = original
  end

  test "over https the manifest's request and download urls are https" do
    https!
    export_id, body = kickoff_and_fetch_completed_export

    assert_equal "https", URI.parse(body.fetch("request")).scheme
    output = body.fetch("output")
    assert output.any?, "expected a completed export to list files"
    output.each do |entry|
      url = URI.parse(entry.fetch("url"))
      assert_equal "https", url.scheme, "expected an https download url, got #{entry['url']}"
      assert_match %r{\A/lakeraven-ehr/exports/#{Regexp.escape(export_id)}/files/[^/]+\z}, url.path
    end
  end

  test "while the app forces TLS no download url is http even on a plain http request" do
    with_force_ssl do
      https!(false)
      _export_id, body = kickoff_and_fetch_completed_export

      assert_equal "https", URI.parse(body.fetch("request")).scheme,
        "force_ssl is on but the manifest's request is #{body['request']}"
      output = body.fetch("output")
      assert output.any?, "expected a completed export to list files"
      output.each do |entry|
        assert_equal "https", URI.parse(entry.fetch("url")).scheme,
          "force_ssl is on but the manifest emitted #{entry['url']}"
      end
    end
  end
end
