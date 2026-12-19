# frozen_string_literal: true

require_relative "stub_helpers"

# Per-scenario singleton stubs. begin_gateway_stubs opens @gateway_stubs;
# stub_gateway and stub_gateway_method append a restore proc;
# restore_gateway_stubs runs that list in reverse and clears it. A stub
# returns the value it was given, including nil and [].
module GatewayStubs
  class NoScenarioError < StandardError; end

  def begin_gateway_stubs
    @gateway_stubs = []
  end

  def stub_gateway(klass, method_name, value)
    require_scenario!(klass, method_name)
    @gateway_stubs << StubHelpers.install_singleton_stub(klass, method_name, value)
  end

  def stub_gateway_method(klass, method_name, &body)
    raise ArgumentError, "stub_gateway_method requires a block" unless block_given?

    require_scenario!(klass, method_name)
    @gateway_stubs << StubHelpers.install_singleton_method(klass, method_name, &body)
  end

  def restore_gateway_stubs
    stubs = @gateway_stubs
    return if stubs.nil?

    @gateway_stubs = nil
    first_error = nil
    stubs.reverse_each do |restore|
      restore.call
    rescue StandardError => error
      first_error ||= error
    end
    raise first_error if first_error
  end

  private

  def require_scenario!(klass, method_name)
    return unless @gateway_stubs.nil?

    raise NoScenarioError, "#{klass}.#{method_name}: stubs are installed in a step"
  end
end
