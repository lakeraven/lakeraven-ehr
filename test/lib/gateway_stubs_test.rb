# frozen_string_literal: true

require "test_helper"
require_relative "../support/gateway_stubs"

class GatewayStubsTest < ActiveSupport::TestCase
  def fresh_host
    Object.new.extend(GatewayStubs)
  end

  def lookup_target
    Class.new do
      def self.lookup(id, status: nil)
        "real-#{id}-#{status}"
      end
    end
  end

  test "stub_gateway returns the given value for any arguments; restore brings the real method back" do
    target = lookup_target
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway(target, :lookup, "stubbed")

    assert_equal "stubbed", target.lookup(99, status: :ignored)
    assert_equal "stubbed", target.lookup("other")

    host.restore_gateway_stubs

    assert_equal "real-7-active", target.lookup(7, status: :active)
  end

  test "stub_gateway returns exactly nil or [] without substituting a default success value" do
    target = lookup_target
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway(target, :lookup, nil)

    assert_nil target.lookup(1)

    host.restore_gateway_stubs
    host.begin_gateway_stubs
    empty = []
    host.stub_gateway(target, :lookup, empty)

    assert_same empty, target.lookup(2)
  end

  test "stub_gateway_method forwards args to the body, propagates raises, and restores" do
    target = lookup_target
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway_method(target, :lookup) do |id, status:|
      "body-#{id}-#{status}"
    end

    assert_equal "body-3-draft", target.lookup(3, status: :draft)

    failure = Class.new(StandardError)
    host.stub_gateway_method(target, :lookup) { |*_args, **_kwargs| raise failure, "synthetic failure" }

    error = assert_raises(failure) { target.lookup(0) }

    assert_equal "synthetic failure", error.message

    host.restore_gateway_stubs

    assert_equal "real-0-", target.lookup(0)
  end

  test "stubbing the same method twice then restoring leaves the original method" do
    target = lookup_target
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway(target, :lookup, :first)
    host.stub_gateway(target, :lookup, :second)

    assert_equal :second, target.lookup(1)

    host.restore_gateway_stubs

    assert_equal "real-1-", target.lookup(1)
    assert_includes target.singleton_class.instance_methods(false), :lookup
  end

  test "restore removes a stub on an inherited singleton method without leaving a copy on the child" do
    parent = Class.new do
      def self.inherited_lookup(code)
        "parent-#{code}"
      end
    end
    target = Class.new(parent)
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway(target, :inherited_lookup, "stubbed")

    assert_equal "stubbed", target.inherited_lookup(1)

    host.restore_gateway_stubs

    assert_equal "parent-1", target.inherited_lookup(1)
    refute_includes target.singleton_class.instance_methods(false), :inherited_lookup
  end

  test "a manual restore proc on @gateway_stubs runs in reverse order among stub installs" do
    target = lookup_target
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway(target, :lookup, :layer_one)
    recorded = []
    host.instance_variable_get(:@gateway_stubs) << -> { recorded << [ :manual, target.lookup(0) ] }
    host.stub_gateway(target, :lookup, :layer_two)

    host.restore_gateway_stubs

    assert_equal [ [ :manual, :layer_one ] ], recorded
    assert_equal "real-0-", target.lookup(0)
  end

  test "stub_gateway and stub_gateway_method outside a scenario raise NoScenarioError and do not replace the method" do
    target = lookup_target
    host = fresh_host

    assert_raises(GatewayStubs::NoScenarioError) { host.stub_gateway(target, :lookup, "leak") }
    assert_equal "real-1-", target.lookup(1)

    assert_raises(GatewayStubs::NoScenarioError) do
      host.stub_gateway_method(target, :lookup) { "leak" }
    end
    assert_equal "real-1-", target.lookup(1)

    host.begin_gateway_stubs
    host.stub_gateway(target, :lookup, "inside")
    host.restore_gateway_stubs

    assert_raises(GatewayStubs::NoScenarioError) { host.stub_gateway(target, :lookup, "after") }
    assert_equal "real-1-", target.lookup(1)
  end

  test "stub_gateway_method without a block raises ArgumentError and leaves the method and stack untouched" do
    target = lookup_target
    host = fresh_host
    host.begin_gateway_stubs

    assert_raises(ArgumentError) { host.stub_gateway_method(target, :lookup) }
    assert_equal "real-4-", target.lookup(4)
    assert_empty host.instance_variable_get(:@gateway_stubs)

    host.restore_gateway_stubs
  end

  test "one failing restore proc still restores other stubs, clears the stack, and re-raises" do
    target = Class.new do
      def self.alpha = :real_alpha
      def self.beta = :real_beta
    end
    host = fresh_host
    host.begin_gateway_stubs
    host.stub_gateway(target, :alpha, :stub_alpha)
    host.stub_gateway(target, :beta, :stub_beta)
    boom = Class.new(StandardError).new("restore broke")
    host.instance_variable_get(:@gateway_stubs) << -> { raise boom }

    raised = assert_raises(boom.class) { host.restore_gateway_stubs }

    assert_equal "restore broke", raised.message
    assert_nil host.instance_variable_get(:@gateway_stubs)
    assert_equal :real_alpha, target.alpha
    assert_equal :real_beta, target.beta
  end

  test "restore_gateway_stubs when no scenario was begun is a no-op" do
    host = fresh_host

    host.restore_gateway_stubs
    assert_nil host.instance_variable_get(:@gateway_stubs)
  end
end
