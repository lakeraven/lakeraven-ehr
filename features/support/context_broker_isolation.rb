# frozen_string_literal: true

# In-process ContextBroker subscriptions survive across scenarios unless
# explicitly torn down. SessionContext rows committed by features are not
# wrapped in a test transaction, so purge them before and after each scenario.
Before do
  Lakeraven::EHR::SessionContext.delete_all
end

After do
  Lakeraven::EHR::SessionContext.delete_all

  next unless instance_variable_defined?(:@context_subscriptions) && @context_subscriptions

  @context_subscriptions.each(&:unsubscribe)
  @context_subscriptions.clear
end
