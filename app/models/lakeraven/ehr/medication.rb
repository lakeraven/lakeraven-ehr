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

      # The Medications of the orders on the patient's active list: what a
      # MedicationRequest of that patient can reference.
      def self.for_patient(dfn)
        for_orders(dfn, MedicationRequest.for_patient(dfn))
      end

      # The same, for a caller that already holds the active list's rows.
      # A row with no RxNorm code, or text that is not a code, gives none, and
      # so do profile rows that disagree on an order's code or name: RPMS
      # holds no one answer, and a code is never guessed.
      def self.for_orders(dfn, order_rows)
        active = order_rows.map { |row| row[:order_id].to_s.strip }.to_set
        rows = gateway.profile_for_patient(dfn).group_by { |row| row[:order_id].to_s.strip }
        rows.slice(*active).filter_map { |_order_id, group| from_rpms_rows(group) }
      end

      # One Medication for an order's profile rows, or none when they do not
      # all say the same thing.
      def self.from_rpms_rows(rows)
        rows.map { |row| [ row[:order_id], row[:rxnorm], row[:name] ].map { |value| value.to_s.strip } }
            .uniq.then { |distinct| from_rpms_row(rows.first) if distinct.one? }
      end

      def self.from_rpms_row(row)
        code = row[:rxnorm].to_s.strip
        order_id = row[:order_id].to_s.strip
        name = row[:name].to_s.strip
        return unless code.match?(/\A[1-9]\d*\z/) && order_id.present? && name.present?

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
