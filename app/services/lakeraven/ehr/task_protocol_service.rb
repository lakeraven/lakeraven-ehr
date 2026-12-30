# frozen_string_literal: true

require "bigdecimal"
require "yaml"

module Lakeraven
  module EHR
    # Guided step verification from injected or seeded protocol definitions.
    # Absent or invalid data never verifies; nothing is defaulted.
    class TaskProtocolService
      PATH = Lakeraven::EHR::Engine.root.join("db/data/task_protocols.yml")
      PROTOCOL_KEYS = %w[title steps].freeze
      KEYS = {
        "confirm" => %w[id instruction modality inline_review],
        "barcode" => %w[id instruction modality expect inline_review],
        "numeric_entry" => %w[id instruction modality expect unit tolerance_percent inline_review]
      }.freeze
      UNSUPPORTED = %w[image voice_entry].freeze
      DECIMAL = /\A-?\d+(?:\.\d+)?\z/
      Step = Data.define(:id, :instruction, :modality, :expect, :unit, :tolerance)

      class Run
        attr_reader :status, :hold_reason
        def initialize(steps, expected)
          @steps, @expected, @index, @status, @hold_reason = steps, expected, 0, :active, nil
        end
        def current_step = (@status == :active ? @steps[@index] : nil)
        def expected_value(field) = @expected[field]
        private
        def hold!(reason) = (@status, @hold_reason = :held, reason)
        def advance!
          @index += 1
          @status = :complete if @index >= @steps.length
        end
      end

      def initialize(definitions: nil)
        @definitions = copy_data(definitions.nil? ? load_seeded : definitions)
      end

      def start(protocol_id:, order:)
        raw = @definitions.is_a?(Hash) ? @definitions[protocol_id.to_s] : nil
        return Result.failure(:unknown_protocol) if raw.nil?
        compiled = compile_protocol(raw)
        return compiled if compiled.is_a?(Result)
        expected = bind_order(order, compiled)
        expected.is_a?(Result) ? expected : Result.success(Run.new(compiled, expected))
      end

      def submit(run, step_id:, modality:, value:, unit:)
        return Result.failure(run.status) unless run.status == :active
        return Result.failure(:wrong_step) unless run.current_step.id == step_id
        reason = verify(run, run.current_step, modality, value, unit)
        return hold(run, reason) if reason
        run.send(:advance!)
        Result.success(run)
      end

      private

      def load_seeded
        return {} unless PATH.file?
        loaded = YAML.safe_load_file(PATH, permitted_classes: [])
        loaded.is_a?(Hash) ? loaded : {}
      end

      def compile_protocol(raw)
        protocol = hash_copy(raw)
        return fail_protocol unless protocol && (protocol.keys - PROTOCOL_KEYS).empty?
        return fail_protocol unless present_text?(protocol["title"])
        steps = protocol["steps"]
        return fail_protocol unless steps.is_a?(Array) && steps.any?
        compiled, seen = [], []
        steps.each do |step_raw|
          step = compile_step(step_raw, seen)
          return step if step.is_a?(Result)
          compiled << step
        end
        compiled.freeze
      end

      def compile_step(raw, seen)
        step = hash_copy(raw)
        return fail_protocol unless step
        modality = step["modality"].to_s
        return Result.failure(:unsupported_modality) if UNSUPPORTED.include?(modality)
        allowed = KEYS[modality]
        return fail_protocol unless allowed && (step.keys - allowed).empty?
        return Result.failure(:inline_review_unsupported) if step["inline_review"]
        return fail_protocol unless present_text?(step["id"]) && present_text?(step["instruction"])
        return fail_protocol if seen.include?(step["id"])
        seen << step["id"]
        build_step(step, modality)
      end

      def build_step(step, modality)
        id, instruction = step["id"].dup.freeze, step["instruction"].dup.freeze
        case modality
        when "confirm"
          Step.new(id:, instruction:, modality: :confirm, expect: nil, unit: nil, tolerance: nil)
        when "barcode"
          return fail_protocol unless present_text?(step["expect"])
          Step.new(id:, instruction:, modality: :barcode, expect: step["expect"].dup.freeze, unit: nil, tolerance: nil)
        else
          tolerance = decimal_rational(step["tolerance_percent"])
          ok = present_text?(step["expect"]) && present_text?(step["unit"]) && tolerance && !tolerance.negative?
          return fail_protocol unless ok
          Step.new(id:, instruction:, modality: :numeric_entry, expect: step["expect"].dup.freeze,
                   unit: step["unit"].dup.freeze, tolerance:)
        end
      end

      def bind_order(order, steps)
        fields = hash_copy(order)
        return Result.failure(:invalid_order) unless fields
        expected = {}
        steps.each do |step|
          next if step.expect.nil? || expected.key?(step.expect)
          bound = bind_field(step, fields[step.expect])
          return bound if bound.is_a?(Result)
          expected[step.expect] = bound
        end
        expected.freeze
      end

      def bind_field(step, value)
        if step.modality == :barcode
          ok = value.is_a?(String) && present_text?(value)
          ok ? value.dup.freeze : Result.failure(:invalid_order, field: step.expect)
        else
          number = decimal_rational(value)
          number&.positive? ? number : Result.failure(:invalid_order, field: step.expect)
        end
      end

      def verify(run, step, modality, value, unit)
        return :wrong_modality unless modality == step.modality
        case step.modality
        when :confirm then (:not_confirmed unless value.equal?(true))
        when :barcode
          expected = run.expected_value(step.expect)
          :barcode_mismatch unless value.is_a?(String) && present_text?(value) && value == expected
        when :numeric_entry
          return :unit_mismatch unless unit == step.unit
          actual = decimal_rational(value)
          return :not_numeric if actual.nil?
          expected = run.expected_value(step.expect)
          :out_of_tolerance if (actual - expected).abs > (expected * step.tolerance / 100)
        end
      end

      def hold(run, reason)
        run.send(:hold!, reason)
        Result.failure(:verification_failed, reason:)
      end

      def decimal_rational(value)
        case value
        when Integer then Rational(value)
        when Rational then value
        when BigDecimal then (value.to_r if value.finite?)
        when Float then (Rational(value.to_s) if value.finite?)
        when String then (Rational(value) if DECIMAL.match?(value))
        end
      end

      def copy_data(value)
        case value
        when Hash then value.each_with_object({}) { |(k, v), h| h[k.to_s] = copy_data(v) }
        when Array then value.map { |item| copy_data(item) }
        when String then value.dup
        else value
        end
      end

      def hash_copy(value) = (copy_data(value) if value.is_a?(Hash))
      def present_text?(value) = value.is_a?(String) && !value.strip.empty?
      def fail_protocol = Result.failure(:invalid_protocol)
    end
  end
end
