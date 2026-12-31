# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class IntakeFormsControllerTest < ActionDispatch::IntegrationTest
      MOUNT = "/lakeraven-ehr"
      BASE = "#{MOUNT}/intake_forms"
      SITE = 101
      OTHER_SITE = 202
      NAME = "Nutrition intake"
      MANAGER_DUZ = "301"
      MANAGER_KEYS = "site_manager"
      DESK_KEYS = "registration_menu"

      teardown do
        if defined?(Lakeraven::EHR::SignedOnSiteGateway)
          Lakeraven::EHR::SignedOnSiteGateway.reader = nil
        end
      end

      test "index lists only this site's forms" do
        signed_on_site(SITE)
        sign_in_site_manager
        seed_form(site_ien: SITE, name: NAME, version: 1, status: "draft")
        seed_form(site_ien: OTHER_SITE, name: "Other form", version: 1, status: "draft")

        get BASE
        assert_response :ok
        assert_includes response.body, NAME
        refute_includes response.body, "Other form"
      end

      test "create stores a draft and redirects to show; new can prefill from an existing version" do
        signed_on_site(SITE)
        sign_in_site_manager
        existing = seed_form(site_ien: SITE, name: NAME, version: 1, status: "active")

        get "#{BASE}/new?from=#{existing.id}"
        assert_response :ok
        assert_includes response.body, NAME

        assert_difference -> { IntakeForm.where(site_ien: SITE).count }, 1 do
          post BASE, params: { intake_form: { name: NAME, questionnaire: sample_questionnaire_json } }
        end
        form = IntakeForm.order(:version).last
        assert_redirected_to "#{BASE}/#{form.id}"
        assert_equal "draft", form.status
        assert_equal 2, form.version
      end

      test "invalid JSON on create returns 422 and stores nothing" do
        signed_on_site(SITE)
        sign_in_site_manager
        before = IntakeForm.count

        post BASE, params: { intake_form: { name: NAME, questionnaire: "not-json" } }
        assert_response :unprocessable_content
        assert_equal before, IntakeForm.count

        post BASE, params: { intake_form: { name: NAME, questionnaire: "[1,2,3]" } }
        assert_response :unprocessable_content
        assert_equal before, IntakeForm.count
      end

      test "publish and retire redirect to show; publish refusal returns 422 naming the item" do
        signed_on_site(SITE)
        sign_in_site_manager
        bad = seed_form(site_ien: SITE, name: NAME, version: 1, status: "draft",
                        questionnaire: { "resourceType" => "Questionnaire",
                                         "item" => [ { "linkId" => "attach", "text" => "SYNTHETIC file", "type" => "attachment" } ] })
        post "#{BASE}/#{bad.id}/publish"
        assert_response :unprocessable_content
        assert_match "attach", response.body
        assert_equal "draft", bad.reload.status

        good = seed_form(site_ien: SITE, name: NAME, version: 2, status: "draft")
        post "#{BASE}/#{good.id}/publish"
        assert_redirected_to "#{BASE}/#{good.id}"
        assert_equal "active", good.reload.status
        assert_equal MANAGER_DUZ, good.published_by_duz

        post "#{BASE}/#{good.id}/retire"
        assert_redirected_to "#{BASE}/#{good.id}"
        assert_equal "retired", good.reload.status
      end

      test "PATCH update is not routed" do
        signed_on_site(SITE)
        sign_in_site_manager
        form = seed_form(site_ien: SITE, name: NAME, version: 1, status: "draft")
        patch "#{BASE}/#{form.id}", params: { intake_form: { name: "hacked" } }
        assert_response :not_found
      end

      test "another site's form returns 404 and changes nothing" do
        signed_on_site(SITE)
        sign_in_site_manager
        other = seed_form(site_ien: OTHER_SITE, name: NAME, version: 1, status: "draft")

        get "#{BASE}/#{other.id}"
        assert_response :not_found

        post "#{BASE}/#{other.id}/publish"
        assert_response :not_found
        assert_equal "draft", other.reload.status
      end

      test "users without intake_form.manage are forbidden and nothing changes" do
        signed_on_site(SITE)
        sign_in_front_desk
        post BASE, params: { intake_form: { name: NAME, questionnaire: sample_questionnaire_json } }
        assert_response :forbidden
        assert_equal 0, IntakeForm.count

        get BASE
        assert_response :forbidden

        draft = seed_form(site_ien: SITE, name: NAME, version: 1, status: "draft")
        active = seed_form(site_ien: SITE, name: "Desk publish retire", version: 1, status: "active")

        post "#{BASE}/#{draft.id}/publish"
        assert_response :forbidden
        assert_equal "draft", draft.reload.status

        post "#{BASE}/#{active.id}/retire"
        assert_response :forbidden
        assert_equal "active", active.reload.status
      end

      test "unsigned users are redirected to login" do
        signed_on_site(SITE)
        get BASE
        assert_response :redirect
        assert_match %r{/login}, response.location
      end

      test "no signed-on site returns 503 and changes nothing" do
        sign_in_site_manager
        Lakeraven::EHR::SignedOnSiteGateway.reader = -> { nil }

        get BASE
        assert_equal 503, response.status

        post BASE, params: { intake_form: { name: NAME, questionnaire: sample_questionnaire_json } }
        assert_equal 503, response.status
        assert_equal 0, IntakeForm.count
      end

      private

      def signed_on_site(ien)
        Lakeraven::EHR::SignedOnSiteGateway.reader = -> { ien }
      end

      def sign_in_site_manager
        post "#{MOUNT}/test_session", params: {
          duz: MANAGER_DUZ, user_type: "user", security_keys: MANAGER_KEYS
        }
      end

      def sign_in_front_desk
        post "#{MOUNT}/test_session", params: {
          duz: "207", user_type: "user", user_name: "PROFILE,REG", security_keys: DESK_KEYS
        }
      end

      def sample_questionnaire_json
        { resourceType: "Questionnaire", item: [ { linkId: "diet", text: "SYNTHETIC diet", type: "string" } ] }.to_json
      end

      def seed_form(site_ien:, name:, version:, status:, questionnaire: nil)
        questionnaire ||= { "resourceType" => "Questionnaire",
                            "item" => [ { "linkId" => "diet", "text" => "SYNTHETIC diet", "type" => "string" } ] }
        form = nil
        1.upto(version) do |v|
          form = IntakeForm.draft!(site_ien: site_ien, name: name, questionnaire: questionnaire)
          next unless v == version

          case status
          when "draft"
            # left as draft
          when "active"
            form.publish!(by: MANAGER_DUZ)
          when "retired"
            form.publish!(by: MANAGER_DUZ)
            form.retire!(by: MANAGER_DUZ)
          else
            raise ArgumentError, "unsupported seed status #{status.inspect}"
          end
        end
        form
      end
    end
  end
end
