# frozen_string_literal: true

require "rpms_rpc/api/pov"
require "rpms_rpc/api/problem"

module Lakeraven
  module EHR
    # Engine-side gateway over RpmsRpc::Problem. The engine vocabulary is
    # "Condition" (matches FHIR / app/models/lakeraven/ehr/condition.rb); the
    # underlying RPC module is "Problem" (IPL terminology).
    #
    # add, and update when the change carries a diagnosis code, refuse a
    # payload Icd10CmSubstanceUseRange calls :sud or :unclassified. The
    # shared problem file has no per-record sensitivity flag, so a write
    # there cannot be pulled back. :not_sud still goes to RpmsRpc::Problem.
    # A refusal is not written anywhere else — there is no Part 2 store.
    # An update that carries no code is not re-read against the row already
    # stored; this gateway does not fetch that row.
    class ConditionGateway
      SUD_WRITE_REFUSAL =
        "refused: shared RPMS problem list has no per-record sensitivity flag, " \
        "and there is no Part 2 store to write instead".freeze
      UNCODED_NARRATIVE_REFUSAL =
        "refused: update rewrites clinical text with no diagnosis code, so it " \
        "cannot be classified against ICD-10-CM; send the code with the text".freeze
      # Keys that carry clinical narrative, as opposed to administrative state
      # such as status or onset. A narrative change is what can silently turn a
      # row into a substance-use record.
      NARRATIVE_KEYS = %i[display description narrative text comment].freeze
      UNCLASSIFIED_WRITE_REFUSAL =
        "refused: condition could not be classified against ICD-10-CM F10-F19; " \
        "not written to the shared RPMS problem list".freeze

      # Every problem status, so inactive and personal-history problems match.
      INTEGRATED_STATUSES = "ASEORIP"

      # ORQQPL LIST answers "Invalid Code (not found in the ICD-9-CM system)"
      # as the code on RPMS, so the ICD-10 code comes from the integrated read
      # (BGOPROB GET), matched by IEN. A failed code read leaves the row
      # :unreadable, never :not_coded: absence of data never verifies.
      def self.for_patient(dfn)
        list = RpmsRpc::Problem.for_patient(dfn.to_s)
        return list unless list.is_a?(Array)

        codes = integrated_codes(dfn)
        list.map { |row| with_icd_code(row, codes) }
      end

      # IEN => [:code, "I10"] | [:blank] | [:unusable]. nil when the read
      # failed or did not answer a list; a non-list answer is logged by its
      # class only. A value that is not ICD-10-CM shaped ("-1",
      # "Invalid Code (...)") is never shown. An IEN listed twice with
      # answers that differ is unusable.
      def self.integrated_codes(dfn)
        rows = RpmsRpc::Problem.integrated(dfn.to_s, statuses: INTEGRATED_STATUSES)
        unless rows.is_a?(Array)
          RpmsReadFailure.not_a_list(noun: "problem codes", returned: rows.class)
                         .log(Rails.logger, "[conditions] integrated code read")
          return nil
        end

        rows.each_with_object({}) do |row, by_ien|
          next unless row.is_a?(Hash)

          ien = row[:ien].to_s
          found = integrated_value(row[:icd_code])
          by_ien[ien] = by_ien.key?(ien) && by_ien[ien] != found ? [ :unusable ] : found
        end
      rescue *RpmsReadFailure::PASS_THROUGH
        raise
      rescue StandardError => e
        RpmsReadFailure.new(e, noun: "problem codes").log(Rails.logger, "[conditions] integrated code read")
        nil
      end
      private_class_method :integrated_codes

      # Blank only when there is nothing but whitespace. One trailing "." is
      # dropped ("I10." is I10); anything else, including a lone ".", must be
      # ICD-10-CM shaped or it is unusable.
      def self.integrated_value(raw)
        text = raw.to_s.strip
        return [ :blank ] if text.empty?

        text = text.delete_suffix(".")
        icd10_cm_code?(text) ? [ :code, text ] : [ :unusable ]
      end
      private_class_method :integrated_value

      def self.with_icd_code(row, codes)
        return row unless row.is_a?(Hash)

        found = codes && codes[row[:ien].to_s]
        code, status =
          if found&.first == :code then [ found.last, :coded ]
          elsif found&.first == :unusable then [ nil, :unreadable ]
          elsif (own = usable_own_code(row)) then [ own, :coded ]
          elsif found && row[:icd_code].to_s.strip.empty? then [ nil, :not_coded ]
          else [ nil, :unreadable ]
          end
        source = row[:icd_code].to_s.strip.presence
        row.merge(
          icd_code: code, icd_status: status,
          icd_code_system: code && Condition::CODE_SYSTEM_URLS["icd10"],
          source_icd_code: source, source_icd_system: source_icd_system(source)
        )
      end
      private_class_method :with_icd_code

      # ORQQPL's own code, kept as RPMS holds it, under the system its shape
      # names. ICD-9-CM is checked first so an ICD-9 V code is never ICD-10-CM.
      def self.source_icd_system(source)
        if source.nil? then nil
        elsif ICD9_CM_CODE.match?(source) then ICD9_CM_SYSTEM
        elsif icd10_cm_code?(source) then Condition::CODE_SYSTEM_URLS["icd10"]
        end
      end
      private_class_method :source_icd_system

      # A blank integrated code with a non-blank ORQQPL code we cannot use
      # (ICD-9, unshaped, inactive) is :unreadable: RPMS holds something.
      # ORQQPL's own code counts only when it is ICD-10-CM shaped and the row
      # is not flagged as an inactive ICD code.
      def self.usable_own_code(row)
        own = row[:icd_code].to_s.strip
        own if row[:inactive_icd] != true && icd10_cm_code?(own)
      end
      private_class_method :usable_own_code

      # ICD-10-CM shaped, and not an ICD-9-CM V code ("V15.82", "V58.67"):
      # every billable ICD-10-CM V code has four characters after the dot.
      ICD9_V_CODE = /\AV\d{2}(?:\.\d{1,2})?\z/
      ICD9_CM_CODE = /\A(?:\d{3}(?:\.\d{1,2})?|V\d{2}(?:\.\d{1,2})?|E\d{3}(?:\.\d)?)\z/
      ICD9_CM_SYSTEM = "http://hl7.org/fhir/sid/icd-9-cm"

      def self.icd10_cm_code?(text)
        Icd10CmSubstanceUseRange::ICD10_CODE.match?(text) && !ICD9_V_CODE.match?(text)
      end
      private_class_method :icd10_cm_code?

      # The diagnoses recorded on the patient's visits (V POV).
      def self.visit_diagnoses(dfn)
        RpmsRpc::Pov.for_patient(dfn.to_s)
      end

      def self.add(dfn, problem)
        refusal = shared_problem_list_refusal(problem)
        return refusal if refusal

        RpmsRpc::Problem.add(dfn.to_s, problem)
      end

      # An update that rewrites CLINICAL TEXT without a diagnosis code is
      # refused. An administrative-only update is not.
      #
      # A gate seat found that `update(dfn, ien, display: "Opioid use
      # disorder")` reached RpmsRpc::Problem.update unchecked, because the
      # classifier only ran when a code was present. This gateway cannot
      # re-read the stored row, so with no code it cannot classify what the
      # new text says — and absence of a code is not evidence the change is
      # safe to put in a file with no per-record sensitivity flag.
      #
      # Narrow on purpose. A first attempt refused EVERY uncoded update and
      # broke `update(dfn, ien, status: "I")` — marking a problem inactive
      # carries no diagnosis and needs no classification. Over-blocking a
      # legitimate administrative write is its own defect, so only changes
      # carrying clinical narrative are refused. The caller's remedy is to
      # send the diagnosis code alongside the text.
      def self.update(dfn, ien, changes)
        if diagnosis_coded?(changes)
          refusal = shared_problem_list_refusal(changes)
          return refusal if refusal
        elsif clinical_narrative?(changes)
          return UNCODED_NARRATIVE_REFUSAL
        end

        RpmsRpc::Problem.update(dfn.to_s, ien.to_s, changes)
      end

      def self.delete(dfn, ien, reason:)
        RpmsRpc::Problem.delete(dfn.to_s, ien.to_s, reason: reason)
      end

      def self.diagnosis_coded?(problem)
        return false unless problem.is_a?(Hash)

        %i[code icd_code].any? { |key| problem.key?(key) || problem.key?(key.to_s) }
      end
      private_class_method :diagnosis_coded?

      def self.clinical_narrative?(changes)
        return false unless changes.is_a?(Hash)

        NARRATIVE_KEYS.any? do |key|
          (changes.key?(key) && changes[key].present?) ||
            (changes.key?(key.to_s) && changes[key.to_s].present?)
        end
      end
      private_class_method :clinical_narrative?

      def self.shared_problem_list_refusal(problem)
        case Icd10CmSubstanceUseRange.classify(problem)
        when :sud
          code = Icd10CmSubstanceUseRange.normalized_code(problem)
          refused_problem("#{code} is in ICD-10-CM F10-F19; #{SUD_WRITE_REFUSAL}")
        when :unclassified
          refused_problem(UNCLASSIFIED_WRITE_REFUSAL)
        end
      end
      private_class_method :shared_problem_list_refusal

      def self.refused_problem(reason)
        { success: false, ien: nil, error: reason }
      end
      private_class_method :refused_problem
    end
  end
end
