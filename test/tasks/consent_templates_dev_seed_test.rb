# frozen_string_literal: true

require "test_helper"
require "rake"

# Development setup installs the synthetic consent templates through the dummy
# app's seeds; every other environment stays explicit (hand-run rake task only).
class ConsentTemplatesDevSeedTest < ActiveSupport::TestCase
  KEYS = %w[bh-treatment telehealth release-of-information].freeze

  setup do
    Lakeraven::EHR::ConsentTemplate.delete_all
    Rails.application.load_tasks
  end

  teardown { Lakeraven::EHR::ConsentTemplate.delete_all }

  def seeds_path
    Rails.root.join("db/seeds.rb")
  end

  def load_seeds_in(env_name)
    assert File.exist?(seeds_path), "expected #{seeds_path} to exist (dummy seeds install templates in development)"
    with_rails_env(env_name) { load seeds_path }
  end

  # Minitest 6 ships no Object#stub, so swap Rails.env on the singleton.
  def with_rails_env(env_name)
    original = Rails.method(:env)
    inquirer = ActiveSupport::EnvironmentInquirer.new(env_name)
    Rails.define_singleton_method(:env) { inquirer }
    yield
  ensure
    Rails.define_singleton_method(:env, original)
  end

  def template_count
    Lakeraven::EHR::ConsentTemplate.count
  end

  test "the dummy seeds file exists" do
    assert File.exist?(seeds_path), "expected #{seeds_path} to exist"
  end

  test "seeding in development installs the three templates" do
    load_seeds_in("development")

    assert_equal 3, template_count
    KEYS.each do |key|
      assert Lakeraven::EHR::ConsentTemplate.exists?(key: key, version: 1), "expected #{key} v1"
    end
  end

  test "seeding development twice leaves each template once" do
    load_seeds_in("development")
    assert_no_difference -> { template_count } do
      load_seeds_in("development")
    end
    KEYS.each do |key|
      assert_equal 1, Lakeraven::EHR::ConsentTemplate.where(key: key).count, "expected #{key} exactly once"
    end
  end

  %w[production test staging].each do |env_name|
    test "seeding in #{env_name} installs no consent template" do
      load_seeds_in(env_name)

      assert_equal 0, template_count
    end
  end

  test "bin/setup seeds after preparing the database" do
    lines = File.readlines(Rails.root.join("bin/setup")).map(&:strip)
    prepare = lines.index { |l| l.include?("bin/rails db:prepare") }
    seed = lines.index { |l| l.include?("bin/rails db:seed") }

    assert prepare, "bin/setup should run bin/rails db:prepare"
    assert seed, "bin/setup should run bin/rails db:seed"
    assert_operator seed, :>, prepare, "db:seed must come after db:prepare"
    assert lines.none? { |l| l.include?("consent_templates:install") },
           "bin/setup must install templates through seeds, not by calling the task directly"
  end

  test "the install task still works by hand in production" do
    task = Rake::Task["lakeraven_ehr:consent_templates:install"]
    task.reenable

    with_rails_env("production") do
      assert_difference -> { template_count }, +3 do
        task.invoke
      end
    end
  ensure
    task&.reenable
  end
end
