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

      def latest_audit_action
        AuditEvent.order(:id).last.action
      end
    end
  end
end
