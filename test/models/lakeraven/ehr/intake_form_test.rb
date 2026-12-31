# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Site managers version FHIR Questionnaire intake forms per site (#1406).
    class IntakeFormTest < ActiveSupport::TestCase
      SITE = 101
      OTHER_SITE = 202
      NAME = "Nutrition intake"
      DUZ = "301"

      teardown do
        if defined?(Lakeraven::EHR::SignedOnSiteGateway)
          Lakeraven::EHR::SignedOnSiteGateway.reader = nil
        end
      end

      test "site_manager maps to CIAV SITE MANAGER and grants intake_form.manage only to that key" do
        assert_equal "CIAV SITE MANAGER", Roles::KEY_NAMES[:site_manager]
        assert Capabilities.allows?(Roles.symbolize_keys([ "CIAV SITE MANAGER" ]), "intake_form.manage")
        refute Capabilities.allows?(Roles.symbolize_keys(%w[AGZMENU]), "intake_form.manage")
        refute Capabilities.allows?(Roles.symbolize_keys(%w[XUPROG XUPROGMODE]), "intake_form.manage")
        refute Capabilities.allows?([], "intake_form.manage")
      end

      test "draft! creates the next version per site and name" do
        q = sample_questionnaire
        v1 = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        v2 = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)

        assert_equal 1, v1.version
        assert_equal "draft", v1.status
        assert_equal 2, v2.version
        assert_equal "draft", v2.status

        other = IntakeForm.draft!(site_ien: OTHER_SITE, name: NAME, questionnaire: q)
        assert_equal 1, other.version, "versions are per site"
      end

      test "draft! strips name and refuses blank name, blank site, or a non-Hash questionnaire" do
        q = sample_questionnaire
        form = IntakeForm.draft!(site_ien: SITE, name: "  #{NAME}  ", questionnaire: q)
        assert_equal NAME, form.name

        assert_raises(ActiveRecord::RecordInvalid) { IntakeForm.draft!(site_ien: SITE, name: "  ", questionnaire: q) }
        assert_raises(ActiveRecord::RecordInvalid) { IntakeForm.draft!(site_ien: nil, name: NAME, questionnaire: q) }
        assert_raises(ActiveRecord::RecordInvalid) { IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: "not a hash") }
      end

      test "rows can only be created as drafts" do
        q = sample_questionnaire
        attrs = { site_ien: SITE, name: NAME, version: 1, questionnaire: q, published_by_duz: DUZ, published_at: Time.current }

        assert_raises(ActiveRecord::ReadOnlyRecord) { IntakeForm.create!(attrs.merge(status: "active")) }
        assert_raises(ActiveRecord::ReadOnlyRecord) { IntakeForm.create!(attrs.merge(status: "retired")) }
      end

      test "publish! activates, records publisher, and retires the previous active version" do
        q = sample_questionnaire
        first = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        first.publish!(by: DUZ)
        second = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q.merge("item" => q["item"] + [
          { "linkId" => "weight", "text" => "SYNTHETIC weight", "type" => "integer" }
        ]))

        freeze_time do
          second.publish!(by: "302")
          first.reload
          second.reload
          assert_equal "retired", first.status
          assert_equal "active", second.status
          assert_equal "302", second.published_by_duz
          assert_equal Time.current, second.published_at
        end
      end

      test "publish! accepts the six supported item types" do
        items = %w[string text boolean choice integer date].map do |type|
          item = { "linkId" => type, "text" => "SYNTHETIC #{type}", "type" => type }
          item["answerOption"] = [ { "valueString" => "yes" } ] if type == "choice"
          item
        end
        form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: { "resourceType" => "Questionnaire", "item" => items })
        assert_nothing_raised { form.publish!(by: DUZ) }
        assert_equal "active", form.status
      end

      test "publish! refuses when not draft, by is blank, or a newer version is already published" do
        q = sample_questionnaire
        active = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        active.publish!(by: DUZ)
        draft = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)

        assert_raises(IntakeForm::Refused) { active.publish!(by: DUZ) }
        assert_raises(IntakeForm::Refused) { draft.publish!(by: "  ") }

        older_draft = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        newer_draft = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        newer_draft.publish!(by: DUZ)
        assert_raises(IntakeForm::Refused) { older_draft.publish!(by: DUZ) }
      end

      test "publish! refuses invalid Questionnaire shape and names the offending item" do
        refused_with_item = ->(questionnaire, link_id) {
          form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: questionnaire)
          error = assert_raises(IntakeForm::Refused) { form.publish!(by: DUZ) }
          assert_includes error.message, link_id
          assert_equal "draft", form.reload.status
        }

        refused_no_item = ->(questionnaire) {
          form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: questionnaire)
          assert_raises(IntakeForm::Refused) { form.publish!(by: DUZ) }
          assert_equal "draft", form.reload.status
        }

        refused_wrong_type = ->(questionnaire) {
          form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: questionnaire)
          error = assert_raises(IntakeForm::Refused) { form.publish!(by: DUZ) }
          assert_includes error.message, "Questionnaire"
          assert_equal "draft", form.reload.status
        }

        refused_wrong_type.call({ "resourceType" => "Patient", "item" => [ item("ok", "string") ] })
        refused_no_item.call({ "resourceType" => "Questionnaire" })
        refused_with_item.call({ "resourceType" => "Questionnaire", "item" => [ { "text" => "no id", "type" => "string" } ] }, "1")
        refused_with_item.call({ "resourceType" => "Questionnaire", "item" => [ { "linkId" => "no-text", "type" => "string" } ] }, "no-text")
        refused_with_item.call({ "resourceType" => "Questionnaire", "item" => [ item("dup", "string"), item("dup", "boolean") ] }, "dup")
        refused_with_item.call({ "resourceType" => "Questionnaire", "item" => [ item("pick", "choice") ] }, "pick")
        refused_with_item.call({ "resourceType" => "Questionnaire",
                                 "item" => [ item("nested", "string").merge("item" => [ item("child", "string") ]) ] }, "nested")
        refused_with_item.call({ "resourceType" => "Questionnaire", "item" => [ item("attach", "attachment") ] }, "attach")
      end

      test "retire! moves active to retired and refuses otherwise" do
        q = sample_questionnaire
        draft = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        assert_raises(IntakeForm::Refused) { draft.retire!(by: DUZ) }

        draft.publish!(by: DUZ)
        draft.retire!(by: DUZ)
        assert_equal "retired", draft.reload.status
        assert draft.questionnaire.present?, "retired version stays readable"

        assert_raises(IntakeForm::Refused) { draft.retire!(by: DUZ) }
      end

      test "to_fhir exposes Questionnaire fields and lifecycle status" do
        q = sample_questionnaire
        form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        fhir = form.to_fhir

        assert_equal "Questionnaire", fhir["resourceType"]
        assert_equal "draft", fhir["status"]
        assert_equal "1", fhir["version"]
        assert_equal NAME, fhir["title"]
        assert_equal q["item"], fhir["item"]

        form.publish!(by: DUZ)
        assert_equal "active", form.to_fhir["status"]
      end

      test "published rows are read-only, including stale in-memory drafts" do
        q = sample_questionnaire
        form = IntakeForm.draft!(site_ien: SITE, name: NAME, questionnaire: q)
        stale = IntakeForm.find(form.id)
        form.publish!(by: DUZ)

        assert_raises(ActiveRecord::ReadOnlyRecord) { form.update!(name: "changed") }
        assert_raises(ActiveRecord::ReadOnlyRecord) { form.update_columns(name: "changed") }
        assert_raises(ActiveRecord::ReadOnlyRecord) { form.destroy! }
        assert_raises(ActiveRecord::ReadOnlyRecord) { form.delete }

        stale.name = "changed"
        assert_raises(ActiveRecord::ReadOnlyRecord) { stale.save! }
        assert_equal NAME, form.reload.name
        assert_equal NAME, stale.reload.name
      end

      test "database enforces version uniqueness, one active per site and name, status, and publish columns" do
        now = Time.current
        base = {
          site_ien: SITE, name: NAME, version: 1, status: "active",
          questionnaire: sample_questionnaire, published_by_duz: DUZ, published_at: now,
          created_at: now, updated_at: now
        }
        IntakeForm.insert_all!([ base ])

        assert_raises(ActiveRecord::RecordNotUnique) do
          IntakeForm.transaction(requires_new: true) do
            IntakeForm.insert_all!([ base.merge(version: 1, updated_at: now) ])
          end
        end

        assert_raises(ActiveRecord::RecordNotUnique) do
          IntakeForm.transaction(requires_new: true) do
            IntakeForm.insert_all!([ base.merge(version: 2) ])
          end
        end

        assert_raises(ActiveRecord::StatementInvalid) do
          IntakeForm.transaction(requires_new: true) do
            IntakeForm.insert_all!([ base.merge(version: 3, status: "not-a-status") ])
          end
        end

        assert_raises(ActiveRecord::StatementInvalid) do
          IntakeForm.transaction(requires_new: true) do
            IntakeForm.insert_all!([ base.merge(version: 4, status: "retired", published_by_duz: nil, published_at: nil) ])
          end
        end
      end

      private

      def item(link_id, type, extra = {})
        { "linkId" => link_id, "text" => "SYNTHETIC #{link_id}", "type" => type }.merge(extra)
      end

      def sample_questionnaire
        { "resourceType" => "Questionnaire", "item" => [ item("diet", "string") ] }
      end
    end
  end
end
