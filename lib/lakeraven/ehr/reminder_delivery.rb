# frozen_string_literal: true

module Lakeraven
  module EHR
    # Host adapter contract:
    #   deliver(channel:, address:, template_id:, variables:) -> :sent, :failed, or :refused
    module ReminderDelivery
    end
  end
end
