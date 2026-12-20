# frozen_string_literal: true

module Lakeraven
  module EHR
    # RelatedPerson read by id (#1022): the emergency contact and next of kin
    # on the RPMS patient record, as "<dfn>-emergency-contact" and
    # "<dfn>-next-of-kin". No search.
    class RelatedPeopleController < ApplicationController
      disclosure_surface :fhir_api

      def self.patient_scoped_actions = %i[show]

      include PatientScopedRead

      # The serializer's KINDS is the one source of the two records, keyed by
      # the record part of the id.
      KINDS = FHIR::RelatedPersonContactSerializer::KINDS.to_h { |kind, info| [ info[:record], kind ] }.freeze

      before_action :require_known_record, only: :show

      private

      # An id naming neither record is a 404 before RPMS is asked.
      def require_known_record
        record = FHIR::PatientScopedId::FORMAT.match(params[:id].to_s)&.[](:record)
        render_egress_not_found unless KINDS.key?(record)
      end

      # Resources carry the record part only; PatientScopedRead prefixes the dfn.
      def patient_resources(dfn)
        contacts = PatientProfileGateway.contacts(dfn)
        KINDS.filter_map do |record, kind|
          resource = FHIR::RelatedPersonContactSerializer.call(dfn: dfn, kind: kind, contact: contacts[kind])
          resource&.merge(id: record)
        end
      end
    end
  end
end
