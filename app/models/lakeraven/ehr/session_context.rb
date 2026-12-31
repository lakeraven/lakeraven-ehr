# frozen_string_literal: true

module Lakeraven
  module EHR
    # One clinician session's open patient and encounter (#306).
    #
    # Shared by every process. `session_digest` is a SHA-256 hex digest of
    # the session id, never the id. `sequence` advances only when the open
    # chart actually changes, and stays when the chart is cleared so a later
    # change cannot reuse it.
    class SessionContext < ApplicationRecord
      self.table_name = "lakeraven_ehr_session_contexts"

      def self.digest(session_id)
        OpenSSL::Digest::SHA256.hexdigest(session_id.to_s)
      end
    end
  end
end
