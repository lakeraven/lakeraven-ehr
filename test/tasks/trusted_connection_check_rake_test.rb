# frozen_string_literal: true

require "test_helper"
require "rake"
require "open3"

class TrustedConnectionCheckRakeTest < ActiveSupport::TestCase
  TASK = "lakeraven_ehr:trusted_connection:check"
  DUMMY_ROOT = File.expand_path("../dummy", __dir__)

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?(TASK)
    Rake::Task[TASK].reenable if Rake::Task.task_defined?(TASK)
  end

  teardown do
    Rake::Task[TASK].reenable if Rake::Task.task_defined?(TASK)
  end

  UP_ONLY = { redirect: { exclude: Lakeraven::EHR::TrustedConnection::HEALTH_CHECK_EXCLUDE } }.freeze

  # The test environment boots without force_ssl, so its stack has no
  # ActionDispatch::SSL; ssl_middleware: true stands in for a production boot.
  # The built stack is frozen and shared, so the task sees a stand-in list.
  def with_app_config(force_ssl:, ssl_options:, assume_ssl: false, ssl_middleware: true, &block)
    config = Rails.application.config
    original_force_ssl = config.force_ssl
    original_ssl_options = config.ssl_options
    original_assume_ssl = config.assume_ssl
    config.force_ssl = force_ssl
    config.ssl_options = ssl_options
    config.assume_ssl = assume_ssl
    stack = Rails.application.middleware.map(&:klass) - [ ActionDispatch::SSL ]
    stack += [ ActionDispatch::SSL ] if ssl_middleware
    with_stub(Rails.application, :middleware, stack, &block)
  ensure
    config.force_ssl = original_force_ssl
    config.ssl_options = original_ssl_options
    config.assume_ssl = original_assume_ssl
  end

  def load_balancer_obligation_line?(out)
    out.lines.any? { |line| line.include?("cleartext_refusal_at_load_balancer") && line.include?("load balancer") }
  end

  def invoke_task
    Rake::Task[TASK].invoke
  end

  def run_production_check(env)
    Open3.capture3(
      { "RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1" }.merge(env),
      "bin/rails", TASK,
      chdir: DUMMY_ROOT
    )
  end

  test "a config that refuses cleartext prints ok and returns normally" do
    with_app_config(force_ssl: true, ssl_options: UP_ONLY) do
      out, _err = capture_io { invoke_task }
      assert_includes out, "trusted connection: ok"
    end
  end

  test "force_ssl off prints the finding to stderr and aborts non-zero" do
    with_app_config(force_ssl: false, ssl_options: {}) do
      error = nil
      _out, err = capture_io do
        error = assert_raises(SystemExit) { invoke_task }
      end
      refute error.success?, "expected a non-zero exit"
      assert_includes err, "force_ssl_off"
    end
  end

  test "the test environment's own config has no TLS, so the check fails closed" do
    error = nil
    capture_io do
      error = assert_raises(SystemExit) { invoke_task }
    end
    refute error.success?, "expected a non-zero exit in a non-TLS environment"
  end

  test "the dummy app's production config passes the check" do
    out, err, status = run_production_check("RAILS_FORCE_SSL" => nil)

    assert status.success?, "expected exit 0, got #{status.exitstatus}\nstdout: #{out}\nstderr: #{err}"
    assert_includes out, "trusted connection: ok"
    assert load_balancer_obligation_line?(out),
      "expected the assume_ssl load balancer obligation on stdout\nstdout: #{out}"
  end

  test "the dummy app's production config with RAILS_FORCE_SSL=false fails the check" do
    out, err, status = run_production_check("RAILS_FORCE_SSL" => "false")

    refute status.success?, "expected a non-zero exit\nstdout: #{out}\nstderr: #{err}"
    assert_includes err, "force_ssl_off"
  end

  test "the task checks the host app's middleware stack" do
    received = nil
    restore = singleton_method_restore(Lakeraven::EHR::TrustedConnection, :findings)
    Lakeraven::EHR::TrustedConnection.define_singleton_method(:findings) do |_config, **options|
      received = options
      []
    end
    begin
      capture_io { invoke_task }
    ensure
      restore&.call
    end

    assert received&.key?(:middleware), "expected findings to be passed middleware:, got #{received.inspect}"
    assert_same Rails.application.middleware, received[:middleware]
  end

  test "the task checks the host app's middleware stack for delegated obligations" do
    received = nil
    restore_findings = install_singleton_stub(Lakeraven::EHR::TrustedConnection, :findings, [])
    restore_delegated = singleton_method_restore(Lakeraven::EHR::TrustedConnection, :delegated)
    Lakeraven::EHR::TrustedConnection.define_singleton_method(:delegated) do |_config, **options|
      received = options
      []
    end
    begin
      capture_io { invoke_task }
    ensure
      restore_delegated&.call
      restore_findings&.call
    end

    assert received&.key?(:middleware), "expected delegated to be passed middleware:, got #{received.inspect}"
    assert_same Rails.application.middleware, received[:middleware]
  end

  test "force_ssl without ActionDispatch::SSL in the running stack aborts with the finding" do
    with_app_config(force_ssl: true, ssl_options: UP_ONLY, ssl_middleware: false) do
      error = nil
      _out, err = capture_io do
        error = assert_raises(SystemExit) { invoke_task }
      end
      refute error.success?, "expected a non-zero exit"
      assert_includes err, "ssl_middleware_missing"
    end
  end

  test "with assume_ssl the ok output still states the load balancer obligation" do
    with_app_config(force_ssl: true, ssl_options: UP_ONLY, assume_ssl: true) do
      out, _err = capture_io { invoke_task }
      assert_includes out, "trusted connection: ok"
      assert load_balancer_obligation_line?(out), "expected the load balancer obligation on stdout\nstdout: #{out}"
    end
  end

  test "without assume_ssl the ok output states the forwarded proto obligation" do
    with_app_config(force_ssl: true, ssl_options: UP_ONLY, assume_ssl: false) do
      out, _err = capture_io { invoke_task }
      ok_at = out.index("trusted connection: ok")
      line = out.lines.find { |l| l.include?("forwarded_proto_set_by_load_balancer") }

      assert ok_at, "expected ok on stdout\nstdout: #{out}"
      assert line, "expected the forwarded proto obligation on stdout\nstdout: #{out}"
      assert_operator out.index(line), :>, ok_at, "expected the obligation after ok\nstdout: #{out}"
      assert_includes line, "load balancer"
      assert_includes line, "X-Forwarded-Proto"
    end
  end
end
