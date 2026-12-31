# frozen_string_literal: true

module Lakeraven
  module EHR
    class SignedOnSiteGateway
      class << self
        def current
          reader.call
        rescue ::RpmsRpc::Error, IOError, SystemCallError => e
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
          ien.positive? ? ien : nil
        end
      end
    end
  end
end
