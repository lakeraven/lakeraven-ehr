# frozen_string_literal: true

# The clinician session's open patient and encounter (#306).
#
# The browser session is a cookie the client holds, so the open chart lives
# in a row every process shares. The unique digest index is the arbiter when
# two requests create that row at once. The column is a SHA-256 hex digest
# of the session id, never the id.
class CreateSessionContexts < ActiveRecord::Migration[8.1]
  def change
    create_table :lakeraven_ehr_session_contexts do |t|
      t.string :session_digest, null: false
      t.string :patient_dfn
      t.string :visit_ien
      t.integer :sequence, null: false, default: 0
      t.timestamps
    end
    add_index :lakeraven_ehr_session_contexts, :session_digest, unique: true,
              name: "index_lakeraven_ehr_session_contexts_on_session_digest"
  end
end
