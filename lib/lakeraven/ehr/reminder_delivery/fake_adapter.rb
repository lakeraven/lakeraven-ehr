# frozen_string_literal: true

module Lakeraven
  module EHR
    module ReminderDelivery
      class FakeAdapter
        attr_reader :deliveries

        def initialize(answer: :sent)
          @answer = answer
          @deliveries = []
        end

        def deliver(channel:, address:, template_id:, variables:)
          @deliveries << { channel: channel, address: address, template_id: template_id, variables: variables }
          @answer
        end
      end
    end
  end
end
