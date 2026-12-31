# frozen_string_literal: true

module Lakeraven
  module EHR
    class SignedOnSiteGateway
      class << self
        def current
          reader.call
        rescue ::RpmsRpc::Error, IOError, SystemCallError, BackendRegistry::UnknownBackendError => e
          Rails.logger.error("[intake] signed-on site read failed: #{e.class}")
          nil
        end

        attr_writer :reader
        def reader = @reader || method(:read_from_rpms)

        private

        def read_from_rpms
          client = BackendRegistry.current.client
          facility = client.respond_to?(:division) ? client.division&.dig(:ien) : nil
          ien = facility.to_i
          return ien if ien.positive?
          Rails.logger.error("[intake] the session has no signed-on division")
          nil
        end
      end
    end
  end
end
