# frozen_string_literal: true

# In-process ContextBroker subscriptions survive across scenarios unless
# explicitly torn down.
After do
  next unless instance_variable_defined?(:@context_subscriptions) && @context_subscriptions

  @context_subscriptions.each(&:unsubscribe)
  @context_subscriptions.clear
end
