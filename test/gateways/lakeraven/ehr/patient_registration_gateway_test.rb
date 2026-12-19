# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class PatientRegistrationGatewayTest < ActiveSupport::TestCase
      Registration = Struct.new(:attrs, keyword_init: true) do
        def register_attrs
          attrs || {}
        end
      end

      class RegisterStub
        def initialize(reply)
          @reply = reply
        end

        def register(_attrs)
          @reply
        end
      end

      def register_via(reply, registration: Registration.new)
        PatientRegistrationGateway.register(registration, via: RegisterStub.new(reply))
      end

      test "success with dfn and hrn is registered" do
        result = register_via({ success: true, dfn: 990_057, created: true, hrn: "990057" })

        assert_predicate result, :registered?
        assert_equal 990_057, result.dfn
        assert_equal "990057", result.hrn
      end

      test "success with dfn and blank hrn is hrn not filed" do
        [ nil, "  " ].each do |hrn|
          result = register_via({ success: true, dfn: 990_057, created: true, hrn: hrn })

          assert_predicate result, :hrn_not_filed?, "expected hrn_not_filed for hrn=#{hrn.inspect}"
          assert_equal 990_057, result.dfn
          refute_predicate result, :registered?
        end
      end

      test "success with hrn but no dfn is an unknown outcome" do
        result = register_via({ success: true, created: true, hrn: "4242" })

        assert_predicate result, :outcome_unknown?
        refute_predicate result, :registered?
        assert_nil result.dfn
        assert_nil result.hrn
      end

      test "success with neither dfn nor hrn is an unknown outcome" do
        result = register_via({ success: true, created: true })

        assert_predicate result, :outcome_unknown?
        refute_predicate result, :registered?
        assert_nil result.dfn
      end

      test "hrn already assigned with dfn is hrn not filed" do
        result = register_via(
          { success: false, error: :hrn_already_assigned, dfn: 990_057, message: "x" }
        )

        assert_predicate result, :hrn_not_filed?
        assert_equal 990_057, result.dfn
        assert_equal "x", result.message
      end

      test "hrn file failed with dfn is hrn not filed" do
        result = register_via(
          { success: false, error: :hrn_file_failed, dfn: 990_057, message: "" }
        )

        assert_predicate result, :hrn_not_filed?
        assert_equal 990_057, result.dfn
      end

      test "no reply is an unknown outcome" do
        result = register_via(nil)

        assert_predicate result, :outcome_unknown?
        assert_nil result.dfn
        assert_nil result.hrn
      end
    end
  end
end
