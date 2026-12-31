# frozen_string_literal: true

class CreateIntakeForms < ActiveRecord::Migration[8.1]
  def change
    create_table :lakeraven_ehr_intake_forms do |t|
      t.integer :site_ien, null: false
      t.string :name, null: false
      t.integer :version, null: false
      t.string :status, null: false, default: "draft"
      t.jsonb :questionnaire, null: false
      t.string :published_by_duz
      t.datetime :published_at
      t.timestamps
      t.index [ :site_ien, :name, :version ], unique: true, name: "index_lakeraven_ehr_intake_forms_site_name_version"
      t.index [ :site_ien, :name ], unique: true, where: "status = 'active'", name: "index_lakeraven_ehr_intake_forms_one_active"
      t.check_constraint "status IN ('draft', 'active', 'retired')", name: "intake_forms_status"
      t.check_constraint "version > 0", name: "intake_forms_version_positive"
      t.check_constraint "status = 'draft' OR (published_by_duz IS NOT NULL AND published_at IS NOT NULL)", name: "intake_forms_published_columns"
    end
  end
end
