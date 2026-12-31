# frozen_string_literal: true

module Lakeraven
  module EHR
    class IntakeForm < ApplicationRecord
      self.table_name = "lakeraven_ehr_intake_forms"
      class Refused < StandardError; end
      STATUSES = %w[draft active retired].freeze
      TYPES = %w[string text boolean choice integer date].freeze

      include ImmutablePersistedRow
      attr_reader :retired_form_id

      before_validation { self.name = name.to_s.squish }
      before_create { raise_readonly_record! unless (status.blank? || status == "draft") && published_by_duz.blank? && published_at.blank? }
      before_update { raise_readonly_record! if will_save_change_to_status? || will_save_change_to_published_by_duz? || will_save_change_to_published_at? }
      around_update :with_draft_lock
      around_destroy :with_draft_lock

      validates :site_ien, presence: true, numericality: { only_integer: true, greater_than: 0 }
      validates :name, presence: true, length: { maximum: 200 }
      validates :version, presence: true
      validates :status, inclusion: { in: STATUSES }
      validate { errors.add(:questionnaire, "must be a Hash") unless questionnaire_before_type_cast.is_a?(Hash) || questionnaire.is_a?(Hash) }
      validate :storable_input

      def self.draft!(site_ien:, name:, questionnaire:)
        form = new(site_ien: site_ien, name: name, status: "draft", questionnaire: questionnaire, version: 1)
        form.validate!
        transaction(requires_new: true) do
          form.version = where(site_ien: form.site_ien, name: form.name).maximum(:version).to_i + 1
          form.tap(&:save!)
        end
      rescue ActiveRecord::RecordNotUnique
        raise Refused, "another version of this form was saved at the same time"
      end

      def publish!(by:)
        raise Refused, "publisher is required" if by.to_s.strip.blank?
        self.class.transaction(requires_new: true) { publish_locked!(by.to_s) }
        reload
      rescue ActiveRecord::RecordNotUnique
        raise Refused, "another version of this form is already active"
      end

      def retire!(by:)
        raise Refused, "publisher is required" if by.to_s.strip.blank?
        self.class.transaction(requires_new: true) { retire_locked! }
        reload
      end

      def to_fhir
        stored = questionnaire.is_a?(Hash) ? questionnaire : {}
        stored.merge("resourceType" => "Questionnaire", "status" => status, "version" => version.to_s, "title" => name)
      end

      def readonly? = persisted? && stored_status != "draft"

      def update_columns(*)
        raise_readonly_record! if persisted?
        super
      end

      private

      def storable_input
        errors.add(:name, "contains a NUL") if name.to_s.include?("\0")
        assigned = questionnaire_before_type_cast
        payload = assigned.is_a?(Hash) ? assigned : questionnaire
        errors.add(:questionnaire, "cannot be stored") if payload.is_a?(Hash) && !storeable_json?(payload)
      end

      def storeable_json?(value)
        case value
        when Hash then value.all? { |key, child| storeable_json?(key) && storeable_json?(child) }
        when Array then value.all? { |child| storeable_json?(child) }
        when String then (s = value.dup.force_encoding(Encoding::UTF_8)).valid_encoding? && !s.include?("\0")
        when Float then value.finite?
        when Integer then value >= -2**63 && value <= 2**63 - 1
        else true
        end
      end

      def with_draft_lock
        self.class.transaction { refuse_unless_draft_locked!; yield }
      end

      def refuse_unless_draft_locked!
        raise_readonly_record! unless self.class.lock.where(id: id).pick(:status) == "draft"
      end

      def stored_status = self.class.where(id: id).pick(:status) || status

      def publish_locked!(by)
        row = locked_family_row!
        raise Refused, "only a draft can be published" unless row.status == "draft"

        QuestionnaireCheck.call!(row.questionnaire)
        newer = self.class.where(site_ien: row.site_ien, name: row.name, status: %w[active retired]).where("version > ?", row.version)
        raise Refused, "a newer version is already published" if newer.exists?

        now = Time.current
        @retired_form_id = self.class.where(site_ien: row.site_ien, name: row.name, status: "active").pick(:id)
        self.class.where(site_ien: row.site_ien, name: row.name, status: "active").update_all(status: "retired", updated_at: now)
        n = self.class.where(id: row.id, status: "draft").update_all(status: "active", published_by_duz: by, published_at: now, updated_at: now)
        raise Refused, "only a draft can be published" unless n == 1
      end

      def retire_locked!
        row = self.class.lock.find(id)
        raise Refused, "only an active form can be retired" unless row.status == "active"
        n = self.class.where(id: row.id, status: "active").update_all(status: "retired", updated_at: Time.current)
        raise Refused, "only an active form can be retired" unless n == 1
      end

      def locked_family_row!
        site, form_name = self.class.where(id: id).pick(:site_ien, :name)
        raise Refused, "form is missing" if site.nil?
        self.class.where(site_ien: site, name: form_name).order(:id).lock.load
        self.class.find(id)
      end
    end
  end
end
