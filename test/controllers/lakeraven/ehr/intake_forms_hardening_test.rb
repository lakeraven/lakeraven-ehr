# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class IntakeFormsHardeningTest < ActionDispatch::IntegrationTest
      MOUNT = "/lakeraven-ehr"
      BASE = "#{MOUNT}/intake_forms"
      SITE = 101
      NAME = "Nutrition intake"
      MANAGER_DUZ = "301"

      teardown do
        Lakeraven::EHR::SignedOnSiteGateway.reader = nil if defined?(Lakeraven::EHR::SignedOnSiteGateway)
      end

      test "a uniqueness collision while saving a draft renders the new page with 422" do
        signed_on_as_manager
        before = IntakeForm.count
        original_save = IntakeForm.instance_method(:save!)
        IntakeForm.define_method(:save!) { |*| raise ActiveRecord::RecordNotUnique, "duplicate key" }

        post BASE, params: { intake_form: { name: NAME, questionnaire: sample_questionnaire_json } }

        assert_response :unprocessable_content
        assert_equal before, IntakeForm.count
        assert_select "form"
      ensure
        IntakeForm.define_method(:save!, original_save) if original_save
      end

      test "hostile create input returns 422 and stores nothing" do
        signed_on_as_manager
        before = IntakeForm.count
        cases = {
          "NUL in name" => { name: "Nutri\u0000tion", questionnaire: sample_questionnaire_json },
          "NUL in questionnaire" => { name: NAME, questionnaire: sample_questionnaire.merge("title" => "SYNTHETIC\u0000title").to_json },
          "unserialisable number" => { name: NAME, questionnaire: sample_questionnaire.merge("n" => 1).to_json.sub('"n":1', '"n":1e400') },
          "name over 200 characters" => { name: "N" * 201, questionnaire: sample_questionnaire_json }
        }

        cases.each do |label, attrs|
          post BASE, params: { intake_form: attrs }
          assert_response :unprocessable_content, label
          assert_equal before, IntakeForm.count, label
        end
      end

      test "publish and retire audit as updates" do
        signed_on_as_manager
        form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: sample_questionnaire)

        post BASE, params: { intake_form: { name: "Other intake", questionnaire: sample_questionnaire_json } }
        assert_equal "C", latest_audit_action

        post "#{BASE}/#{form.id}/publish"
        assert_redirected_to "#{BASE}/#{form.id}"
        assert_equal "U", latest_audit_action

        post "#{BASE}/#{form.id}/retire"
        assert_redirected_to "#{BASE}/#{form.id}"
        assert_equal "U", latest_audit_action
      end

      test "a questionnaire integer outside signed 64-bit range returns 422 and stores nothing" do
        signed_on_as_manager
        before = IntakeForm.count
        huge = sample_questionnaire.merge("n" => 0).to_json.sub('"n":0', "\"n\":#{'9' * 140_000}")

        post BASE, params: { intake_form: { name: NAME, questionnaire: huge } }

        assert_response :unprocessable_content
        assert_equal before, IntakeForm.count
      end

      test "create, publish and retire audits name the form and the action" do
        signed_on_as_manager
        first = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: sample_questionnaire)
        first.publish!(by: MANAGER_DUZ)

        post BASE, params: { intake_form: { name: NAME, questionnaire: sample_questionnaire_json } }
        created = IntakeForm.order(:id).last
        assert_redirected_to "#{BASE}/#{created.id}"
        assert_equal created.id.to_s, latest_audit.entity_identifier
        assert_match(/\Aintake form create/, latest_audit.outcome_desc.to_s)

        post "#{BASE}/#{created.id}/publish"
        assert_redirected_to "#{BASE}/#{created.id}"
        assert_equal created.id.to_s, latest_audit.entity_identifier
        assert_equal "intake form publish; retired form #{first.id}", latest_audit.outcome_desc

        post "#{BASE}/#{created.id}/retire"
        assert_redirected_to "#{BASE}/#{created.id}"
        assert_equal created.id.to_s, latest_audit.entity_identifier
        assert_equal "intake form retire", latest_audit.outcome_desc
      end

      test "a draft cannot be activated by writing lifecycle columns" do
        signed_on_as_manager
        draft = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: sample_questionnaire)

        assert_raises(ActiveRecord::ReadOnlyRecord) do
          draft.update!(status: "active", published_by_duz: "x", published_at: Time.current)
        end
        draft.reload
        assert_equal "draft", draft.status
        assert_nil draft.published_by_duz
        assert_nil draft.published_at
      end

      test "invalid UTF-8 questionnaire value or key is refused and stores nothing" do
        signed_on_as_manager
        before = IntakeForm.count
        {
          "invalid UTF-8 value" => '{"resourceType":"Questionnaire","t":"\udfff"}',
          "invalid UTF-8 key" => '{"\udfff":1}'
        }.each do |label, text|
          post BASE, params: { intake_form: { name: NAME, questionnaire: text } }
          assert_response :unprocessable_content, label
          assert_equal before, IntakeForm.count, label
        end

        {
          "invalid UTF-8 value" => JSON.parse('{"resourceType":"Questionnaire","t":"\udfff"}'),
          "invalid UTF-8 key" => JSON.parse('{"\udfff":1}')
        }.each do |label, questionnaire|
          error = assert_raises(ActiveRecord::RecordInvalid, label) do
            IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: questionnaire)
          end
          assert error.record.errors[:questionnaire].any?, label
          assert_equal before, IntakeForm.count, label
        end
      end

      test "no signed-on division returns 503 when it could not be determined" do
        post "#{MOUNT}/test_session", params: {
          duz: MANAGER_DUZ, user_type: "user", security_keys: "site_manager"
        }
        Lakeraven::EHR::SignedOnSiteGateway.reader = -> { nil }

        get BASE
        assert_equal 503, response.status
        assert_includes response.body, "could not be determined"
        assert_includes response.body, "RPMS gave none or did not answer"
        assert_includes response.body, "Nothing was read or changed"

        Lakeraven::EHR::SignedOnSiteGateway.reader = -> { raise BackendRegistry::UnknownBackendError, "missing" }
        get BASE
        assert_equal 503, response.status
        assert_includes response.body, "could not be determined"
        assert_equal 0, IntakeForm.count
      end

      private

      def signed_on_as_manager
        Lakeraven::EHR::SignedOnSiteGateway.reader = -> { SITE }
        post "#{MOUNT}/test_session", params: {
          duz: MANAGER_DUZ, user_type: "user", security_keys: "site_manager"
        }
      end

      def sample_questionnaire
        { "resourceType" => "Questionnaire", "item" => [ { "linkId" => "diet", "text" => "SYNTHETIC diet", "type" => "string" } ] }
      end

      def sample_questionnaire_json = sample_questionnaire.to_json

      def latest_audit = AuditEvent.order(:id).last
      def latest_audit_action = latest_audit.action
    end
  end
end
