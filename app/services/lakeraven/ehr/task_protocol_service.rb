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
          @steps, @expected, @index, @status, @hold_reason, @lock = steps, expected, 0, :active, nil, Mutex.new
        end
        def current_step = (@status == :active ? @steps[@index] : nil)
        def inspect = "#<#{self.class.name} status=#{@status.inspect} hold_reason=#{@hold_reason.inspect}>"
        def pretty_print(printer) = printer.text(inspect)
        def as_json(*) = { "status" => @status.to_s, "hold_reason" => @hold_reason&.to_s }
        def instance_values = as_json
        def encode_with(_coder) = raise TypeError
        def marshal_dump = raise TypeError
        private_class_method :new
        private
        def initialize_copy(_run) = raise TypeError
        def expected_value(field) = @expected[field]
        def with_lock(&) = @lock.synchronize(&)
        def hold!(reason)
          @status, @hold_reason = :held, reason if @status == :active
        end
        def advance!
          return unless @status == :active

          @index += 1
          @status = :complete if @index >= @steps.length
        end
      end

      def initialize(definitions: nil)
        source = definitions.nil? ? load_seeded : definitions
        @definitions = copy_data(source)
      end

      def start(protocol_id:, order:)
        wanted = protocol_id.to_s
        return Result.failure(:unknown_protocol) unless present_text?(wanted)
        slice = protocol_slice(wanted)
        return Result.failure(:unknown_protocol) if slice.nil? || slice.empty?
        protocol = hash_copy(slice)
        return fail_protocol unless protocol
        compiled = compile_protocol(protocol[wanted])
        return compiled if compiled.is_a?(Result)
        expected = bind_order(order, compiled)
        expected.is_a?(Result) ? expected : Result.success(Run.send(:new, compiled, expected))
      end

      def submit(run, step_id:, modality:, value:, unit: nil)
        return Result.failure(:invalid_run) unless run.is_a?(Run)
        run.send(:with_lock) do
          return Result.failure(run.status) unless run.status == :active
          return Result.failure(:wrong_step) unless run.current_step.id == step_id
          reason = verify(run, run.current_step, modality, value, unit)
          return hold(run, reason) if reason
          run.send(:advance!)
          Result.success(run)
        end
      end

      private

      def load_seeded
        loaded = YAML.safe_load_file(PATH, permitted_classes: [])
        raise TypeError, "unreadable task protocols" unless loaded.is_a?(Hash)
        loaded
      end

      def compile_protocol(raw)
        protocol = hash_copy(raw)
        return fail_protocol unless protocol && (protocol.keys - PROTOCOL_KEYS).empty?
        return fail_protocol unless present_text?(protocol["title"])
        steps = protocol["steps"]
        return fail_protocol unless steps.is_a?(Array) && steps.any?
        compiled, seen, expects = [], [], {}
        steps.each do |step_raw|
          step = compile_step(step_raw, seen)
          return step if step.is_a?(Result)
          return fail_protocol if mixed_expect?(expects, step)
          compiled << step
        end
        compiled.freeze
      end

      def mixed_expect?(expects, step)
        return false if step.expect.nil?
        pair = [ step.modality, step.unit ]
        return true if expects.key?(step.expect) && expects[step.expect] != pair
        expects[step.expect] = pair
        false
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
          ok = present_text?(step["expect"]) && present_text?(step["unit"]) &&
               tolerance && !tolerance.negative? && tolerance < 100
          return fail_protocol unless ok
          Step.new(id:, instruction:, modality: :numeric_entry, expect: step["expect"].dup.freeze,
                   unit: step["unit"].dup.freeze, tolerance:)
        end
      end

      def bind_order(order, steps)
        fields = order_copy(order)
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

      def order_copy(order)
        return unless order.is_a?(Hash)
        fields = {}
        order.each do |key, value|
          name = key.to_s
          return if fields.key?(name)
          fields[name] = value
        end
        fields
      end

      def bind_field(step, value)
        if step.modality == :barcode
          ok = present_text?(value)
          ok ? value.dup.freeze : Result.failure(:invalid_order, field: step.expect)
        else
          number = decimal_rational(value)
          number&.positive? ? number : Result.failure(:invalid_order, field: step.expect)
        end
      end

      def verify(run, step, modality, value, unit)
        return :wrong_modality unless modality.is_a?(Symbol) && modality == step.modality
        case step.modality
        when :confirm then (:not_confirmed unless value.equal?(true))
        when :barcode
          expected = run.send(:expected_value, step.expect)
          :barcode_mismatch unless present_text?(value) && expected == value
        when :numeric_entry
          return :unit_mismatch unless unit.is_a?(String) && step.unit == unit
          actual = decimal_rational(value)
          return :not_numeric if actual.nil?
          expected = run.send(:expected_value, step.expect)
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
        when String then (Rational(value) if usable_text?(value) && DECIMAL.match?(value))
        end
      end

      def copy_data(value)
        case value
        when Hash then value.each_with_object({}) { |(k, v), h| h[k] = copy_data(v) }
        when Array then value.map { |item| copy_data(item) }
        when String then value.dup
        else value
        end
      end

      def protocol_slice(protocol_id)
        return unless @definitions.is_a?(Hash)
        wanted = protocol_id.to_s
        @definitions.select { |key, _value| key.to_s == wanted }
      end

      def hash_copy(value)
        return unless value.is_a?(Hash)
        fields = {}
        value.each do |key, item|
          name = key.to_s
          return if fields.key?(name)
          fields[name] = copy_data(item)
        end
        fields
      end
      def usable_text?(value)
        value.is_a?(String) && value.encoding.ascii_compatible? && value.valid_encoding?
      end
      def present_text?(value) = usable_text?(value) && !value.strip.empty?
      def fail_protocol = Result.failure(:invalid_protocol)
    end
  end
end
