# frozen_string_literal: true

require "rpms_rpc/api/patient"
require "rpms_rpc/api/tribal"

module Lakeraven
  module EHR
    # Registering a new patient (rpms-ux S-REG-02) through RpmsRpc::Patient.register:
    # AG's own add (AGG ADD NEW PATIENT), after the gem's candidate lookup. The
    # gem decides identity: a name or date of birth already on file comes back as
    # :duplicate_identity with the candidates' DFNs, and only allow_duplicate:
    # true, after a person has reviewed them, files anyway. Nothing here second-
    # guesses that answer.
    #
    # Front-desk registration asks the gem to mint the site health record number
    # (hrn_source: :derive, HRN := DFN) and to read that number back from HEALTH
    # RECORD NO. before it reports success. A success reply is :registered only
    # when both the DFN and that hrn are present, and the result carries the
    # reply's hrn. The DFN is where the chart lives, never the number shown. A
    # success reply with no DFN (blank) is :unknown, whatever its hrn. A success
    # reply with a DFN and a blank hrn is :hrn_not_filed (the chart exists and
    # no number was confirmed). :hrn_already_assigned with a DFN is that same
    # missing-number outcome, and keeps the reply's message; without a DFN it
    # stays :refused.
    class PatientRegistrationGateway
      Result = Data.define(:status, :dfn, :candidate_dfns, :message, :hrn) do
        def registered? = status == :registered
        def possible_matches? = status == :possible_matches
        def hrn_not_filed? = status == :hrn_not_filed
        def outcome_unknown? = status == :unknown
      end

      PICK_LIMIT = 25

      def self.register(registration, allow_duplicate: false, via: ::RpmsRpc::Patient)
        attrs = registration.register_attrs
        attrs = attrs.merge(allow_duplicate: true) if allow_duplicate == true
        result_for(via.register(attrs))
      rescue ::RpmsRpc::Error, IOError, SystemCallError => e
        # An error mid-call: the add may already have filed (the gem says so for a
        # frame error), so the outcome is unknown, never "not registered".
        Rails.logger.error("[registration] register raised #{e.class}; the outcome is unknown")
        unknown
      end

      # The tribes and communities whose names start with the text, for the
      # clerk to choose from. Empty text lists nothing.
      def self.tribes(part, via: ::RpmsRpc::Tribal)
        return [] if part.to_s.strip.empty?

        Array(via.tribes(part: part.to_s.strip.upcase)).first(PICK_LIMIT)
      end

      def self.communities(part, via: ::RpmsRpc::Tribal)
        return [] if part.to_s.strip.empty?

        Array(via.communities(part: part.to_s.strip.upcase)).first(PICK_LIMIT)
      end

      # Errors where AG created the chart and then did not file a health record
      # number. :hrn_already_assigned counts only when the reply names the DFN.
      HRN_UNCONFIRMED = %i[hrn_file_failed hrn_already_assigned].freeze

      def self.result_for(reply)
        # No answer: the add may have filed, so a retry could file a second chart.
        return unknown if reply.nil?
        return confirmed_registration(reply) if reply[:success]
        return unconfirmed_hrn(reply) if reply[:dfn].present? && HRN_UNCONFIRMED.include?(reply[:error])

        if reply[:error] == :duplicate_identity
          return Result.new(status: :possible_matches, dfn: nil, candidate_dfns: Array(reply[:candidate_dfns]), message: nil, hrn: nil)
        end

        Result.new(status: :refused, dfn: nil, candidate_dfns: [], message: reply[:message].to_s, hrn: nil)
      end

      # :registered only when both the DFN and HEALTH RECORD NO. are present.
      # A blank DFN is an unknown outcome, whatever the hrn. A DFN with a blank
      # hrn is a chart with no confirmed number.
      def self.confirmed_registration(reply)
        return unknown if reply[:dfn].blank?
        return unconfirmed_hrn(reply) if reply[:hrn].blank?

        Result.new(status: :registered, dfn: reply[:dfn], candidate_dfns: [], message: nil, hrn: reply[:hrn])
      end

      def self.unconfirmed_hrn(reply)
        return unknown if reply[:dfn].blank?

        Result.new(status: :hrn_not_filed, dfn: reply[:dfn], candidate_dfns: [], message: reply[:message].to_s, hrn: nil)
      end

      def self.unknown = Result.new(status: :unknown, dfn: nil, candidate_dfns: [], message: nil, hrn: nil)
      private_class_method :result_for, :confirmed_registration, :unconfirmed_hrn, :unknown
    end
  end
end
