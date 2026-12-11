# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class ResultTest < ActiveSupport::TestCase
      test "success builds a success with payload and empty extras" do
        payload = { encounter_ien: 1001, location: "SYNTH CLINIC" }
        result = Result.success(payload)

        assert_predicate result, :success?
        refute_predicate result, :failure?
        assert_nil result.error
        assert_equal payload, result.payload
        assert_equal({}, result.extras)
      end

      test "success allows a nil payload" do
        result = Result.success(nil)

        assert_predicate result, :success?
        refute_predicate result, :failure?
        assert_nil result.error
        assert_nil result.payload
        assert_equal({}, result.extras)
      end

      test "failure builds a failure with error symbol and nil payload" do
        result = Result.failure(:not_found)

        refute_predicate result, :success?
        assert_predicate result, :failure?
        assert_equal :not_found, result.error
        assert_nil result.payload
        assert_equal({}, result.extras)
      end

      test "failure captures keyword extras" do
        result = Result.failure(:invalid_input, field: :dfn, message: "dfn missing")

        assert_predicate result, :failure?
        assert_equal :invalid_input, result.error
        assert_equal({ field: :dfn, message: "dfn missing" }, result.extras)
      end

      test "failure rejects a nil reason" do
        assert_raises(ArgumentError) { Result.failure(nil) }
      end

      test "failure rejects a string reason" do
        assert_raises(ArgumentError) { Result.failure("not_found") }
      end

      test "failure rejects a blank symbol reason" do
        assert_raises(ArgumentError) { Result.failure(:"") }
      end

      test "new keyword form supports explicit success" do
        result = Result.new(success: true, payload: 1)

        assert_predicate result, :success?
        refute_predicate result, :failure?
        assert_nil result.error
        assert_equal 1, result.payload
      end

      test "new keyword form supports explicit failure" do
        result = Result.new(success: false, error: :x)

        refute_predicate result, :success?
        assert_predicate result, :failure?
        assert_equal :x, result.error
      end

      test "new rejects success carrying an error" do
        assert_raises(ArgumentError) { Result.new(success: true, error: :x) }
      end

      test "new rejects failure with no reason" do
        assert_raises(ArgumentError) { Result.new(success: false) }
      end

      test "new rejects non-boolean success values" do
        assert_raises(ArgumentError) { Result.new(success: "yes", payload: 1) }
        assert_raises(ArgumentError) { Result.new(success: nil) }
      end

      test "instances and extras are frozen" do
        result = Result.failure(:invalid_input, field: :dfn)

        assert_predicate result, :frozen?
        assert_predicate result.extras, :frozen?
        assert_raises(FrozenError) { result.extras[:field] = :visit_ien }
      end

      test "value equality distinguishes success failure and differing errors" do
        assert_equal Result.success(1), Result.success(1)
        refute_equal Result.failure(:a), Result.failure(:b)
        refute_equal Result.success(nil), Result.failure(:a)
      end
    end
  end
end
