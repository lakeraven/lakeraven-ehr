# frozen_string_literal: true

module Lakeraven
  module EHR
    # One PractitionerRole: a practitioner's role at one INSTITUTION they may
    # sign on to, as RpmsRpc::Practitioner.roles answers it (#1031). It carries
    # only what RPMS gave: no specialty, telecom, endpoint, location, active or
    # period, and no US Core profile claim (it cannot yet meet pd-1).
    class PractitionerDivisionRole
      # One rule for every duz and division ien: a positive whole number of at
      # most 15 digits.
      POSITIVE_WHOLE_NUMBER = /[1-9]\d{0,14}/
      POSITIVE_WHOLE_NUMBER_FORMAT = /\A#{POSITIVE_WHOLE_NUMBER}\z/

      attr_reader :duz, :division_ien, :division_name, :provider_class

      def initialize(duz:, division_ien:, division_name:, provider_class: nil)
        @duz = duz
        @division_ien = division_ien
        @division_name = division_name
        @provider_class = provider_class
      end

      def id = "#{duz}-#{division_ien}"

      def to_fhir
        fhir = {
          resourceType: "PractitionerRole",
          id: id,
          practitioner: { reference: "Practitioner/#{duz}" },
          organization: { reference: "Organization/#{division_ien}", display: division_name }
        }
        fhir[:code] = [ { text: provider_class } ] if provider_class.present?
        fhir
      end
    end
  end
end
