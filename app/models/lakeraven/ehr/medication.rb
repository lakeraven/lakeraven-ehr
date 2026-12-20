# frozen_string_literal: true

module Lakeraven
  module EHR
    # The RxNorm-coded drug a MedicationRequest references (#1023). Built only
    # from RPMS profile rows that hold a numeric RxNorm code: a row with no
    # code, or text that is not one, gives no Medication.
    class Medication
      include ActiveModel::Model
      include ActiveModel::Attributes

      RXNORM = "http://www.nlm.nih.gov/research/umls/rxnorm"

      attribute :ien, :string
      attribute :order_id, :string
      attribute :rxnorm_code, :string
      attribute :name, :string

      # -- Gateway DI -----------------------------------------------------------

      class << self
        attr_writer :gateway

        def gateway
          @gateway || MedicationRequestGateway
        end
      end

      def self.for_patient(dfn)
        gateway.profile_for_patient(dfn).filter_map { |row| from_rpms_row(row) }
      end

      def self.from_rpms_row(row)
        code = row[:rxnorm].to_s.strip
        order_id = row[:order_id].to_s.strip
        name = row[:name].to_s.strip
        return unless code.match?(/\A\d+\z/) && order_id.present? && name.present?

        new(ien: MedicationRequest.fhir_id(order_id), order_id: order_id, rxnorm_code: code, name: name)
      end

      # The coding has no display: the RPMS drug name is not the RxNorm
      # display, so it is only the concept's text.
      def to_fhir
        {
          resourceType: "Medication",
          id: ien,
          code: { coding: [ { system: RXNORM, code: rxnorm_code } ], text: name }
        }
      end
    end
  end
end
