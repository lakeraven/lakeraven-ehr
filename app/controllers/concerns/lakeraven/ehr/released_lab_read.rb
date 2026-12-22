# frozen_string_literal: true

module Lakeraven
  module EHR
    # A FHIR read of a patient's released lab specimens (LabGateway), shared
    # by Specimen and Observation (#1025), and how an RPMS error answers it.
    module ReleasedLabRead
      extend ActiveSupport::Concern

      # RPMS answers nothing before a patient's first result: the read stops there.
      HISTORY_FLOOR = Date.new(1900, 1, 1)

      included do
        # An RPMS error is never an empty or partial bundle. The message stays
        # in the log. This handler is declared after ApplicationController's,
        # so Rails tries it first: a missing RPMS identity is handed back to
        # the parent's answer. (The other RpmsReadFailure::PASS_THROUGH errors
        # are answered before this runs: sign-in-again and an exhausted pool
        # by the around_action, and the unrecorded-access error is no
        # RpmsRpc::Error.)
        rescue_from ::RpmsRpc::Error do |error|
          next render_no_rpms_identity if error.is_a?(::RpmsRpc::NotConfiguredError)

          Rails.logger.error("[rpms] #{controller_path}##{action_name} raised #{error.class}")
          if error.is_a?(::RpmsRpc::Client::RpcRefusedError)
            render_operation_outcome(status: :forbidden, severity: "error", code: "forbidden",
                                     diagnostics: "Access to #{fhir_resource_type} is not permitted for this user.")
          else
            render_operation_outcome(status: :service_unavailable, severity: "error", code: "transient",
                                     diagnostics: "RPMS did not answer.")
          end
        end
      end

      private

      # Each released specimen with the nth-among-identical-keys ordinal its
      # ids are built from. A dfn that is not its own canonical form names no
      # patient, and the gateway refuses it: answer without asking RPMS.
      def released_lab_specimens(dfn)
        return [] unless Patient.canonical_dfn(dfn) == dfn.to_s

        seen = Hash.new(0)
        unreleased = false
        specimens = LabGateway.released_results(dfn, from: lab_history_from, to: SiteTime.today,
                                                     on_unreleased: -> { unreleased = true })
        @labs_omitted = unreleased || specimens.any?(&:omits_from_fhir?)
        specimens.map { |specimen| [ specimen, (seen[specimen.record_key] += 1) - 1 ] }
      end

      # How far back RPMS is read: the whole history, unless a search narrows it.
      def lab_history_from
        HISTORY_FLOOR
      end
    end
  end
end
