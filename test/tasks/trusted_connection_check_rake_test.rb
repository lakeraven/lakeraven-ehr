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

  def with_app_config(force_ssl:, ssl_options:)
    config = Rails.application.config
    original_force_ssl = config.force_ssl
    original_ssl_options = config.ssl_options
    config.force_ssl = force_ssl
    config.ssl_options = ssl_options
    yield
  ensure
    config.force_ssl = original_force_ssl
    config.ssl_options = original_ssl_options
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
    up_only = { redirect: { exclude: ->(request) { request.path == "/up" } } }

    with_app_config(force_ssl: true, ssl_options: up_only) do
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
  end

  test "the dummy app's production config with RAILS_FORCE_SSL=false fails the check" do
    out, err, status = run_production_check("RAILS_FORCE_SSL" => "false")

    refute status.success?, "expected a non-zero exit\nstdout: #{out}\nstderr: #{err}"
    assert_includes err, "force_ssl_off"
  end
end
