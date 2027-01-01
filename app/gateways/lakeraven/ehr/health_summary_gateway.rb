# frozen_string_literal: true

require "rpms_rpc/api/health_summary"

module Lakeraven
  module EHR
    # A patient's RPMS health summary, by type (#1339). Read only, over
    # RpmsRpc::HealthSummary: summary_types (the IHS HEALTH SUMMARY TYPE file,
    # #9001015) and for_patient (the IHS report through ORWRP REPORT TEXT).
    #
    # The broker client answers most failures with an error summary
    # ({ type: "ERROR", error: ... }) rather than raising, and answers nil
    # when the type list cannot be read whole. Every reply that is not the
    # shape a complete summary has raises Unreadable, so a page never shows
    # a partial or empty summary as complete. Broker errors (RpcError and its
    # RpcRefusedError) raise through unchanged for the caller to classify.
    #
    # Exception messages here are fixed text: neither the broker's message
    # nor any patient data is put in one.
    class HealthSummaryGateway
      class Unreadable < StandardError; end
      class UnknownSummaryType < StandardError; end

      # How a complete report ends. RpmsRpc::HealthSummary describes the
      # layout HSX^ORWRPBHS prints: each page opens with HEADER^APCHS0, and
      # "the report closes with \"*** END *\"" (the closing confidentiality
      # line, "*** END  CONFIDENTIAL PATIENT INFORMATION ..."). Text whose last
      # non-blank line does not start with this was cut off before its end.
      REPORT_END_PREFIX = "*** END "

      # The site's health summary type names, in the order RPMS lists them.
      def self.summary_types(via: default_provider)
        CapabilityGuard.ensure!(:pcc_screens)

        read_type_names(via)
      end

      # { type:, sections: [{ name:, content: }] } for the patient's summary
      # of `summary_type`, a type name the site defines (any case). The
      # site's spelling is what RPMS is asked for. `types` is the site's
      # type names when the caller has already read them (summary_types);
      # otherwise they are read here. A type not on file raises
      # UnknownSummaryType before the summary is asked for.
      def self.for_patient(dfn, summary_type:, via: default_provider, types: nil)
        CapabilityGuard.ensure!(:pcc_screens)

        canonical = Patient.canonical_dfn(dfn)
        raise Unreadable, "health summary request names no patient" if canonical.nil?

        names = types.nil? ? read_type_names(via) : checked_type_names(types)
        wanted = summary_type.to_s.strip
        resolved = names.find { |name| name.casecmp?(wanted) } unless wanted.empty?
        raise UnknownSummaryType, "health summary type is not defined at this site" if resolved.nil?

        build(via.for_patient(canonical, summary_type: resolved), resolved)
      end

      def self.read_type_names(via)
        reply = via.summary_types
        raise Unreadable, "health summary types reply is not a list" unless reply.is_a?(Array)

        reply.map do |row|
          name = row.is_a?(Hash) ? row[:name] : nil
          raise Unreadable, "health summary type has no name" unless present_string?(name)

          name
        end
      end
      private_class_method :read_type_names

      def self.checked_type_names(types)
        raise Unreadable, "health summary types are not a list" unless types.is_a?(Array) && types.all? { |t| present_string?(t) }

        types
      end
      private_class_method :checked_type_names

      def self.build(reply, resolved)
        raise Unreadable, "health summary reply is not a summary" unless reply.is_a?(Hash)
        raise Unreadable, "health summary reply is an error summary" if reply.key?(:error)
        raise Unreadable, "health summary reply is of another type" unless reply[:type].is_a?(String) && reply[:type].casecmp?(resolved)

        sections = reply[:sections]
        raise Unreadable, "health summary has no sections" unless sections.is_a?(Array) && sections.any?

        check_report_text(reply[:raw_content])

        { type: resolved, sections: sections.map { |section| build_section(section) } }
      end
      private_class_method :build

      # The report text must be whole: its last non-blank line is the END
      # line, and no line carries RPMS's generation-fault text (which
      # HSX^ORWRPBHS prints after any partial output, and the broker client
      # only recognises at the very start). The text itself is never put in
      # the exception or returned to callers.
      def self.check_report_text(raw)
        raise Unreadable, "health summary reply has no report text" unless present_string?(raw)

        lines = raw.split(/\r?\n/)
        raise Unreadable, "health summary report faulted" if lines.any? { |line| line.include?(::RpmsRpc::HealthSummary::REPORT_FAULT) }

        last = lines.reverse_each.find { |line| !line.strip.empty? }
        raise Unreadable, "health summary report is incomplete" unless last.start_with?(REPORT_END_PREFIX)
      end
      private_class_method :check_report_text

      def self.build_section(section)
        raise Unreadable, "health summary section is not a section" unless section.is_a?(Hash)
        raise Unreadable, "health summary section has no name" unless present_string?(section[:name])
        raise Unreadable, "health summary section has no text" unless section[:content].is_a?(String)

        { name: section[:name], content: section[:content] }
      end
      private_class_method :build_section

      def self.present_string?(value)
        value.is_a?(String) && !value.strip.empty?
      end
      private_class_method :present_string?

      def self.default_provider
        ::RpmsRpc::HealthSummary
      end
    end
  end
end
