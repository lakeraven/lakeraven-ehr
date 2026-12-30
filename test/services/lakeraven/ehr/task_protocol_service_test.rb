# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class TaskProtocolServiceTest < ActiveSupport::TestCase
      SYNTHETIC_DRUG_NDC = "00000-0000-01"
      SYNTHETIC_DILUENT_NDC = "00000-0000-02"
      SYNTHETIC_VIAL_NDC = "00000-0000-03"
      SERIAL_PROBE_DRUG_NDC = "99988-7766-55"
      SERIAL_PROBE_DILUENT_NDC = "99988-7766-56"
      SERIAL_PROBE_VOLUME = "12.375"
      ORDERED_VALUE_PROBES = [
        SERIAL_PROBE_DRUG_NDC,
        SERIAL_PROBE_DILUENT_NDC,
        SERIAL_PROBE_VOLUME
      ].freeze

      CoercingModalityProbe = Struct.new(:compared, keyword_init: true) do
        def initialize(**)
          super(compared: false)
        end

        def ==(_other)
          self.compared = true
          true
        end
      end

      CoercingUnitProbe = Struct.new(:display, :compared, keyword_init: true) do
        def initialize(display:, **)
          super(display: display, compared: false)
        end

        def to_str
          display
        end

        def ==(_other)
          self.compared = true
          true
        end
      end

      class PausingBarcodeValue < String
        def initialize(content, entered:, release:)
          @entered = entered
          @release = release
          @strip_hooked = false
          super(content)
        end

        def strip
          unless @strip_hooked
            @strip_hooked = true
            @entered << true
            released = @release.pop(timeout: 5)
            raise "thread A blocked in strip past timeout" if released.nil?
          end
          super
        end
      end

      def iv_order(overrides = {})
        {
          "drug_ndc" => SYNTHETIC_DRUG_NDC,
          "diluent_ndc" => SYNTHETIC_DILUENT_NDC,
          "drug_volume_ml" => 10
        }.merge(overrides.transform_keys(&:to_s))
      end

      def reconstitution_order(overrides = {})
        {
          "vial_ndc" => SYNTHETIC_VIAL_NDC,
          "diluent_ndc" => SYNTHETIC_DILUENT_NDC,
          "diluent_volume_ml" => 5
        }.merge(overrides.transform_keys(&:to_s))
      end

      def minimal_definitions
        {
          "mini" => {
            "title" => "Mini protocol",
            "steps" => [
              { "id" => "confirm_only", "instruction" => "Acknowledge", "modality" => "confirm" }
            ]
          }
        }
      end

      def answer_for_step(step, order)
        case step.modality
        when :confirm
          { modality: :confirm, value: true, unit: nil }
        when :barcode
          key = step.id.include?("diluent") ? "diluent_ndc" : barcode_expect_key(step.id, order)
          { modality: :barcode, value: order.fetch(key), unit: nil }
        when :numeric_entry
          key = numeric_expect_key(step.id, order)
          { modality: :numeric_entry, value: order.fetch(key), unit: "mL" }
        else
          raise "unexpected modality #{step.modality} for #{step.id}"
        end
      end

      def barcode_expect_key(step_id, order)
        return "vial_ndc" if step_id.include?("vial")
        return "diluent_ndc" if step_id.include?("diluent")
        return "drug_ndc" if step_id.include?("drug") || order.key?("drug_ndc")

        order.keys.find { |k| k.end_with?("_ndc") } || "drug_ndc"
      end

      def numeric_expect_key(step_id, order)
        return "diluent_volume_ml" if step_id.include?("diluent")
        return "drug_volume_ml" if order.key?("drug_volume_ml")

        order.keys.find { |k| k.end_with?("_volume_ml") } || "drug_volume_ml"
      end

      def submit_step(service, run, step, answer)
        service.submit(
          run,
          step_id: step.id,
          modality: answer[:modality],
          value: answer[:value],
          unit: answer[:unit]
        )
      end

      def complete_run(service, run, order)
        while run.status == :active
          step = run.current_step
          result = submit_step(service, run, step, answer_for_step(step, order))
          assert result.success?, "step #{step.id} failed: #{result.error.inspect} #{result.extras.inspect}"
          assert_same run, result.payload
        end
        run
      end

      # -- Seeded protocols ----------------------------------------------------

      test "start iv_admixture returns an active run on the first confirm step" do
        service = TaskProtocolService.new
        result = service.start(protocol_id: "iv_admixture", order: iv_order)

        assert result.success?, result.error.inspect
        run = result.payload
        assert_equal :active, run.status
        assert_nil run.hold_reason
        assert_equal "hand_hygiene", run.current_step.id
        assert_equal :confirm, run.current_step.modality
        assert run.current_step.instruction.present?
      end

      test "start lyophilized_reconstitution returns an active run" do
        service = TaskProtocolService.new
        result = service.start(protocol_id: "lyophilized_reconstitution", order: reconstitution_order)

        assert result.success?
        run = result.payload
        assert_equal :active, run.status
        assert_equal "hand_hygiene", run.current_step.id
      end

      test "iv_admixture happy path completes all five steps" do
        service = TaskProtocolService.new
        result = service.start(protocol_id: "iv_admixture", order: iv_order)
        run = result.payload

        complete_run(service, run, iv_order)

        assert_equal :complete, run.status
        assert_nil run.current_step
        assert_nil run.hold_reason
      end

      test "lyophilized reconstitution happy path completes" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "lyophilized_reconstitution", order: reconstitution_order).payload

        complete_run(service, run, reconstitution_order)

        assert_equal :complete, run.status
      end

      test "order keys may be supplied as symbols at start" do
        service = TaskProtocolService.new
        order = {
          drug_ndc: SYNTHETIC_DRUG_NDC,
          diluent_ndc: SYNTHETIC_DILUENT_NDC,
          drug_volume_ml: 10
        }
        run = service.start(protocol_id: "iv_admixture", order: order).payload

        complete_run(service, run, iv_order)
        assert_equal :complete, run.status
      end

      # -- Verification failures (hold) ----------------------------------------

      test "wrong drug NDC scan holds with barcode_mismatch" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })

        result = service.submit(
          run,
          step_id: "scan_drug",
          modality: :barcode,
          value: "00000-9999-99",
          unit: nil
        )

        assert result.failure?
        assert_equal :verification_failed, result.error
        assert_equal :barcode_mismatch, result.extras[:reason]
        assert_equal :held, run.status
        assert_equal :barcode_mismatch, run.hold_reason
        assert_nil run.current_step
      end

      test "out-of-tolerance drug volume holds with out_of_tolerance" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order("drug_volume_ml" => 10)).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        submit_step(
          service, run, run.current_step,
          { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
        )

        result = service.submit(
          run,
          step_id: "draw_volume",
          modality: :numeric_entry,
          value: "10.501",
          unit: "mL"
        )

        assert result.failure?
        assert_equal :verification_failed, result.error
        assert_equal :out_of_tolerance, result.extras[:reason]
        assert_equal :held, run.status
        assert_equal :out_of_tolerance, run.hold_reason
        assert_nil run.current_step
      end

      test "tolerance boundary passes at exactly five percent high and low" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order("drug_volume_ml" => "10")).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        submit_step(
          service, run, run.current_step,
          { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
        )

        %w[10.5 9.5].each do |within|
          run = service.start(protocol_id: "iv_admixture", order: iv_order("drug_volume_ml" => "10")).payload
          submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
          submit_step(
            service, run, run.current_step,
            { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
          )
          result = service.submit(
            run,
            step_id: "draw_volume",
            modality: :numeric_entry,
            value: within,
            unit: "mL"
          )
          assert result.success?, "expected #{within} to pass: #{result.error.inspect}"
        end
      end

      test "values just outside tolerance fail" do
        service = TaskProtocolService.new
        %w[10.501 9.499].each do |outside|
          run = service.start(protocol_id: "iv_admixture", order: iv_order("drug_volume_ml" => "10")).payload
          submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
          submit_step(
            service, run, run.current_step,
            { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
          )
          result = service.submit(
            run,
            step_id: "draw_volume",
            modality: :numeric_entry,
            value: outside,
            unit: "mL"
          )
          assert result.failure?
          assert_equal :verification_failed, result.error
          assert_equal :out_of_tolerance, result.extras[:reason]
        end
      end

      test "confirm rejects non-boolean true with not_confirmed" do
        service = TaskProtocolService.new(definitions: minimal_definitions)
        run = service.start(protocol_id: "mini", order: {}).payload

        [ "true", "yes", 1, nil, false ].each do |bad|
          run = service.start(protocol_id: "mini", order: {}).payload
          result = service.submit(run, step_id: "confirm_only", modality: :confirm, value: bad, unit: nil)
          assert_equal :not_confirmed, result.extras[:reason], "value #{bad.inspect}"
          assert_equal :held, run.status
        end
      end

      test "wrong modality on submit holds" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload

        result = service.submit(run, step_id: "hand_hygiene", modality: :barcode, value: "x", unit: nil)

        assert_equal :wrong_modality, result.extras[:reason]
        assert_equal :held, run.status
      end

      test "numeric unit mismatch holds" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        submit_step(
          service, run, run.current_step,
          { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
        )

        result = service.submit(
          run,
          step_id: "draw_volume",
          modality: :numeric_entry,
          value: 10,
          unit: "L"
        )

        assert_equal :unit_mismatch, result.extras[:reason]
      end

      test "missing numeric unit on submit holds with unit_mismatch" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        submit_step(
          service, run, run.current_step,
          { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
        )

        result = service.submit(
          run,
          step_id: "draw_volume",
          modality: :numeric_entry,
          value: 10,
          unit: nil
        )

        assert_equal :unit_mismatch, result.extras[:reason]
      end

      test "non-numeric volume values hold with not_numeric" do
        service = TaskProtocolService.new
        bad_values = [ "4.5 mL", "1e1", "0x5", "", nil, true, Float::NAN, Float::INFINITY ]

        bad_values.each do |bad|
          run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
          submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
          submit_step(
            service, run, run.current_step,
            { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
          )
          result = service.submit(
            run,
            step_id: "draw_volume",
            modality: :numeric_entry,
            value: bad,
            unit: "mL"
          )
          assert_equal :not_numeric, result.extras[:reason], "value #{bad.inspect}"
        end
      end

      test "barcode mismatch treats blank and non-string as mismatch" do
        service = TaskProtocolService.new

        [ "", nil, 123 ].each do |bad|
          run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
          submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
          result = service.submit(
            run,
            step_id: "scan_drug",
            modality: :barcode,
            value: bad,
            unit: nil
          )
          assert_equal :barcode_mismatch, result.extras[:reason]
        end
      end

      # -- Submit refusals (run unchanged) -------------------------------------

      test "retransmitting an earlier step returns wrong_step without advancing" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        assert_equal "scan_drug", run.current_step.id

        result = service.submit(
          run,
          step_id: "hand_hygiene",
          modality: :confirm,
          value: true,
          unit: nil
        )

        assert_equal :wrong_step, result.error
        assert_equal :active, run.status
        assert_equal "scan_drug", run.current_step.id
      end

      test "submit on held run returns held" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        service.submit(run, step_id: "hand_hygiene", modality: :barcode, value: "nope", unit: nil)
        assert_equal :held, run.status

        result = service.submit(
          run,
          step_id: "hand_hygiene",
          modality: :confirm,
          value: true,
          unit: nil
        )

        assert_equal :held, result.error
        assert_equal :held, run.status
        assert_nil run.current_step
      end

      test "submit after complete returns complete" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        complete_run(service, run, iv_order)

        result = service.submit(
          run,
          step_id: "label_confirm",
          modality: :confirm,
          value: true,
          unit: nil
        )

        assert_equal :complete, result.error
        assert_equal :complete, run.status
      end

      # -- start failures ------------------------------------------------------

      test "start unknown protocol" do
        result = TaskProtocolService.new.start(protocol_id: "missing", order: {})

        assert_equal :unknown_protocol, result.error
        assert_nil result.payload
      end

      test "injected definition with image step refuses unsupported_modality" do
        definitions = {
          "img" => {
            "title" => "Image step",
            "steps" => [
              { "id" => "photo", "instruction" => "Capture", "modality" => "image" }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "img", order: {})

        assert_equal :unsupported_modality, result.error
      end

      test "injected definition with voice_entry refuses unsupported_modality" do
        definitions = {
          "voice" => {
            "title" => "Voice",
            "steps" => [
              { "id" => "say", "instruction" => "Speak", "modality" => "voice_entry" }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "voice", order: {})

        assert_equal :unsupported_modality, result.error
      end

      test "inline_review on a step refuses inline_review_unsupported" do
        definitions = {
          "reviewed" => {
            "title" => "Review",
            "steps" => [
              {
                "id" => "chk",
                "instruction" => "Check",
                "modality" => "confirm",
                "inline_review" => true
              }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "reviewed", order: {})

        assert_equal :inline_review_unsupported, result.error
      end

      test "invalid_protocol when steps are empty" do
        definitions = { "empty" => { "title" => "Empty", "steps" => [] } }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "empty", order: {})

        assert_equal :invalid_protocol, result.error
      end

      test "invalid_protocol for duplicate step ids" do
        definitions = {
          "dup" => {
            "title" => "Dup",
            "steps" => [
              { "id" => "same", "instruction" => "One", "modality" => "confirm" },
              { "id" => "same", "instruction" => "Two", "modality" => "confirm" }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "dup", order: {})

        assert_equal :invalid_protocol, result.error
      end

      test "invalid_protocol for unknown modality or unknown step keys" do
        unknown_modality = {
          "x" => {
            "title" => "X",
            "steps" => [
              { "id" => "s", "instruction" => "S", "modality" => "retina_scan" }
            ]
          }
        }
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: unknown_modality).start(protocol_id: "x", order: {}).error

        unknown_key = {
          "y" => {
            "title" => "Y",
            "steps" => [
              { "id" => "s", "instruction" => "S", "modality" => "confirm", "bonus" => true }
            ]
          }
        }
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: unknown_key).start(protocol_id: "y", order: {}).error
      end

      test "invalid_protocol for blank step id or instruction" do
        definitions = {
          "blank" => {
            "title" => "Blank",
            "steps" => [
              { "id" => "  ", "instruction" => "OK", "modality" => "confirm" }
            ]
          }
        }
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: definitions).start(protocol_id: "blank", order: {}).error

        definitions["blank"]["steps"] = [
          { "id" => "ok", "instruction" => "", "modality" => "confirm" }
        ]
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: definitions).start(protocol_id: "blank", order: {}).error
      end

      test "invalid_protocol for barcode step without expect" do
        definitions = {
          "bad" => {
            "title" => "Bad",
            "steps" => [
              { "id" => "scan", "instruction" => "Scan", "modality" => "barcode" }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "bad", order: { "drug_ndc" => "x" })

        assert_equal :invalid_protocol, result.error
      end

      test "invalid_protocol for numeric step missing unit or tolerance" do
        definitions = {
          "num" => {
            "title" => "Num",
            "steps" => [
              {
                "id" => "vol",
                "instruction" => "Volume",
                "modality" => "numeric_entry",
                "expect" => "volume_ml"
              }
            ]
          }
        }
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: definitions).start(protocol_id: "num", order: { "volume_ml" => 1 }).error

        definitions["num"]["steps"][0]["unit"] = "mL"
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: definitions).start(protocol_id: "num", order: { "volume_ml" => 1 }).error

        definitions["num"]["steps"][0]["tolerance_percent"] = -1
        assert_equal :invalid_protocol,
                     TaskProtocolService.new(definitions: definitions).start(protocol_id: "num", order: { "volume_ml" => 1 }).error
      end

      test "invalid_order when expected barcode field is blank" do
        result = TaskProtocolService.new.start(
          protocol_id: "iv_admixture",
          order: iv_order("drug_ndc" => "   ")
        )

        assert_equal :invalid_order, result.error
        assert_equal "drug_ndc", result.extras[:field]
      end

      test "invalid_order when expected numeric field is not a positive finite value" do
        result = TaskProtocolService.new.start(
          protocol_id: "iv_admixture",
          order: iv_order("drug_volume_ml" => 0)
        )

        assert_equal :invalid_order, result.error
        assert_equal "drug_volume_ml", result.extras[:field]
      end

      # -- Run encapsulation ---------------------------------------------------

      test "run exposes no public writers for status or current step" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: iv_order).payload

        refute run.respond_to?(:status=)
        refute run.respond_to?(:current_step=)
        refute run.respond_to?(:hold_reason=)
      end

      # -- Injected custom definition ------------------------------------------

      test "custom injected definition drives confirm-only completion" do
        service = TaskProtocolService.new(definitions: minimal_definitions)
        run = service.start(protocol_id: "mini", order: {}).payload
        result = service.submit(run, step_id: "confirm_only", modality: :confirm, value: true, unit: nil)

        assert result.success?
        assert_equal :complete, run.status
      end

      # -- Spec contract additions (#397) --------------------------------------

      test "invalid_protocol when two steps share expect key across different modalities barcode then numeric" do
        definitions = {
          "mixed_expect" => {
            "title" => "Mixed expect",
            "steps" => [
              { "id" => "scan", "instruction" => "Scan", "modality" => "barcode", "expect" => "item_key" },
              {
                "id" => "enter",
                "instruction" => "Enter",
                "modality" => "numeric_entry",
                "expect" => "item_key",
                "unit" => "mL",
                "tolerance_percent" => 5
              }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(
          protocol_id: "mixed_expect",
          order: { "item_key" => SYNTHETIC_DRUG_NDC }
        )

        assert_equal :invalid_protocol, result.error
      end

      test "invalid_protocol when two steps share expect key across different modalities numeric then barcode" do
        definitions = {
          "mixed_expect_rev" => {
            "title" => "Mixed expect reversed",
            "steps" => [
              {
                "id" => "enter",
                "instruction" => "Enter",
                "modality" => "numeric_entry",
                "expect" => "item_key",
                "unit" => "mL",
                "tolerance_percent" => 5
              },
              { "id" => "scan", "instruction" => "Scan", "modality" => "barcode", "expect" => "item_key" }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(
          protocol_id: "mixed_expect_rev",
          order: { "item_key" => SYNTHETIC_DRUG_NDC }
        )

        assert_equal :invalid_protocol, result.error
      end

      test "start allows two steps sharing expect when modality is the same" do
        definitions = {
          "shared_barcode" => {
            "title" => "Shared barcode expect",
            "steps" => [
              { "id" => "scan_one", "instruction" => "Scan one", "modality" => "barcode", "expect" => "drug_ndc" },
              { "id" => "scan_two", "instruction" => "Scan two", "modality" => "barcode", "expect" => "drug_ndc" }
            ]
          }
        }
        service = TaskProtocolService.new(definitions: definitions)
        result = service.start(protocol_id: "shared_barcode", order: { "drug_ndc" => SYNTHETIC_DRUG_NDC })

        assert result.success?, result.error.inspect
      end

      test "invalid_protocol when numeric tolerance_percent is 100 or greater" do
        base = {
          "tol" => {
            "title" => "Tolerance bound",
            "steps" => [
              {
                "id" => "vol",
                "instruction" => "Volume",
                "modality" => "numeric_entry",
                "expect" => "volume_ml",
                "unit" => "mL",
                "tolerance_percent" => 100
              }
            ]
          }
        }
        order = { "volume_ml" => 10 }
        service = TaskProtocolService.new(definitions: base)
        assert_equal :invalid_protocol, service.start(protocol_id: "tol", order: order).error

        base["tol"]["steps"][0]["tolerance_percent"] = 200
        service = TaskProtocolService.new(definitions: base)
        assert_equal :invalid_protocol, service.start(protocol_id: "tol", order: order).error
      end

      test "invalid encoding strings never raise on barcode submit" do
        invalid_utf8 = "\xff\xfe".dup.force_encoding(Encoding::UTF_8)
        utf16_value = SYNTHETIC_DRUG_NDC.encode(Encoding::UTF_16LE)

        [ invalid_utf8, utf16_value ].each do |bad_scan|
          service = TaskProtocolService.new
          run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
          submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })

          result = assert_nothing_raised do
            service.submit(run, step_id: "scan_drug", modality: :barcode, value: bad_scan, unit: nil)
          end

          assert_equal :barcode_mismatch, result.extras[:reason]
        end
      end

      test "invalid encoding strings never raise on numeric submit" do
        invalid_utf8 = "\xff\xfe".dup.force_encoding(Encoding::UTF_8)
        utf16_value = "10".encode(Encoding::UTF_16LE)

        [ invalid_utf8, utf16_value ].each do |bad_entry|
          service = TaskProtocolService.new
          run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
          submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
          submit_step(
            service, run, run.current_step,
            { modality: :barcode, value: SYNTHETIC_DRUG_NDC, unit: nil }
          )

          result = assert_nothing_raised do
            service.submit(run, step_id: "draw_volume", modality: :numeric_entry, value: bad_entry, unit: "mL")
          end

          assert_equal :not_numeric, result.extras[:reason]
        end
      end

      test "invalid encoding order values never raise and yield invalid_order with field" do
        invalid_utf8 = "\xff\xfe".dup.force_encoding(Encoding::UTF_8)
        utf16_ndc = SYNTHETIC_DRUG_NDC.encode(Encoding::UTF_16LE)
        service = TaskProtocolService.new

        [ invalid_utf8, utf16_ndc ].each do |bad_order_value|
          result = assert_nothing_raised do
            service.start(protocol_id: "iv_admixture", order: iv_order("drug_ndc" => bad_order_value))
          end

          assert_equal :invalid_order, result.error
          assert_equal "drug_ndc", result.extras[:field]
        end
      end

      test "start invalid_order when order keys collide as strings and symbols" do
        result = TaskProtocolService.new.start(
          protocol_id: "iv_admixture",
          order: {
            "drug_ndc" => SYNTHETIC_DRUG_NDC,
            :drug_ndc => "00000-9999-99",
            "diluent_ndc" => SYNTHETIC_DILUENT_NDC,
            "drug_volume_ml" => 10
          }
        )

        assert_equal :invalid_order, result.error
      end

      test "run does not publicly expose ordered expected values" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: iv_order).payload

        refute run.respond_to?(:expected_value)
      end

      test "submit omits optional unit keyword on confirm steps" do
        service = TaskProtocolService.new(definitions: minimal_definitions)
        run = service.start(protocol_id: "mini", order: {}).payload

        result = assert_nothing_raised do
          service.submit(run, step_id: "confirm_only", modality: :confirm, value: true)
        end

        assert result.success?, result.error.inspect
        assert_equal :complete, run.status
      end

      # -- Spec contract additions (#397 review round 2) -----------------------

      test "invalid_protocol when two numeric steps share expect with different units" do
        definitions = {
          "dual_unit" => {
            "title" => "Dual unit",
            "steps" => [
              {
                "id" => "vol_ml",
                "instruction" => "Milliliters",
                "modality" => "numeric_entry",
                "expect" => "amount",
                "unit" => "mL",
                "tolerance_percent" => 5
              },
              {
                "id" => "vol_l",
                "instruction" => "Liters",
                "modality" => "numeric_entry",
                "expect" => "amount",
                "unit" => "L",
                "tolerance_percent" => 10
              }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(
          protocol_id: "dual_unit",
          order: { "amount" => 10 }
        )

        assert_equal :invalid_protocol, result.error
      end

      test "start allows two numeric steps sharing expect when unit matches even with different tolerances" do
        definitions = {
          "shared_numeric" => {
            "title" => "Shared numeric expect",
            "steps" => [
              {
                "id" => "first",
                "instruction" => "First",
                "modality" => "numeric_entry",
                "expect" => "volume_ml",
                "unit" => "mL",
                "tolerance_percent" => 5
              },
              {
                "id" => "second",
                "instruction" => "Second",
                "modality" => "numeric_entry",
                "expect" => "volume_ml",
                "unit" => "mL",
                "tolerance_percent" => 10
              }
            ]
          }
        }
        service = TaskProtocolService.new(definitions: definitions)
        result = service.start(protocol_id: "shared_numeric", order: { "volume_ml" => 10 })

        assert result.success?, result.error.inspect
      end

      test "run inspect and start Result inspect omit ordered values such as drug NDC" do
        service = TaskProtocolService.new
        result = service.start(protocol_id: "iv_admixture", order: iv_order)
        run = result.payload

        ordered_values = [ SYNTHETIC_DRUG_NDC, SYNTHETIC_DILUENT_NDC ]
        ordered_values.each do |value|
          refute_includes run.inspect, value, "run.inspect leaked #{value}"
          refute_includes result.inspect, value, "start Result.inspect leaked #{value}"
        end
      end

      test "invalid_protocol when protocol definition keys collide after to_s" do
        definitions = {
          "collide" => {
            "title" => "String title",
            :title => "Symbol title",
            "steps" => [
              { "id" => "only", "instruction" => "Acknowledge", "modality" => "confirm" }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(protocol_id: "collide", order: {})

        assert_equal :invalid_protocol, result.error
      end

      test "invalid_protocol when step definition keys collide after to_s" do
        definitions = {
          "step_collide" => {
            "title" => "Step collide",
            "steps" => [
              {
                "id" => "vol",
                "instruction" => "Volume",
                "modality" => "numeric_entry",
                "expect" => "volume_ml",
                :expect => "other_field",
                "unit" => "mL",
                "tolerance_percent" => 5
              }
            ]
          }
        }
        result = TaskProtocolService.new(definitions: definitions).start(
          protocol_id: "step_collide",
          order: { "volume_ml" => 10, "other_field" => 10 }
        )

        assert_equal :invalid_protocol, result.error
      end

      test "submit with nil run returns invalid_run without raising" do
        service = TaskProtocolService.new

        result = assert_nothing_raised do
          service.submit(nil, step_id: "hand_hygiene", modality: :confirm, value: true, unit: nil)
        end

        assert result.failure?
        assert_equal :invalid_run, result.error
      end

      test "submit with non-run object returns invalid_run without raising" do
        service = TaskProtocolService.new
        bad_runs = [ {}, Object.new, "not a run", 42 ]

        bad_runs.each do |bad_run|
          result = assert_nothing_raised do
            service.submit(bad_run, step_id: "x", modality: :confirm, value: true, unit: nil)
          end

          assert result.failure?, "expected failure for #{bad_run.class}"
          assert_equal :invalid_run, result.error
        end
      end

      # -- Spec contract additions (#397 review round 3) -----------------------

      test "invalid_protocol when top-level injected protocol ids collide after to_s string then symbol" do
        strict = {
          "title" => "Strict",
          "steps" => [
            { "id" => "only", "instruction" => "Acknowledge", "modality" => "confirm" }
          ]
        }
        loose = { "title" => "Loose", "steps" => [] }
        definitions = { "p" => strict, :p => loose }.merge(minimal_definitions)
        service = TaskProtocolService.new(definitions: definitions)

        assert_equal :invalid_protocol, service.start(protocol_id: "p", order: {}).error
        assert service.start(protocol_id: "mini", order: {}).success?
      end

      test "invalid_protocol when top-level injected protocol ids collide after to_s symbol then string" do
        strict = {
          "title" => "Strict",
          "steps" => [
            { "id" => "only", "instruction" => "Acknowledge", "modality" => "confirm" }
          ]
        }
        loose = { "title" => "Loose", "steps" => [] }
        definitions = { :p => loose, "p" => strict }.merge(minimal_definitions)
        service = TaskProtocolService.new(definitions: definitions)

        assert_equal :invalid_protocol, service.start(protocol_id: "p", order: {}).error
        assert service.start(protocol_id: "mini", order: {}).success?
      end

      test "run dup and run clone raise TypeError" do
        run = TaskProtocolService.new(definitions: minimal_definitions)
          .start(protocol_id: "mini", order: {}).payload

        assert_raises(TypeError) { run.dup }
        assert_raises(TypeError) { run.clone }
      end

      test "seeded task_protocols.yml has no duplicate mapping keys at any depth" do
        path = TaskProtocolService::PATH
        duplicates = duplicate_mapping_keys_in_psych_ast(path)

        assert_empty duplicates, "duplicate YAML mapping keys: #{duplicates.join(", ")}"
      end

      # -- Spec contract additions (#397 run serialisation) --------------------

      test "run as_json exposes only status and hold_reason for active held and complete runs" do
        service = TaskProtocolService.new
        order = probe_iv_order

        active = service.start(protocol_id: "iv_admixture", order: order).payload
        active_json = active.as_json
        assert_sanitized_run_json_hash(active_json)
        assert_equal "active", active_json["status"]
        assert_nil active_json["hold_reason"]

        held = held_probe_run(service, order)
        held_json = held.as_json
        assert_sanitized_run_json_hash(held_json)
        assert_equal "held", held_json["status"]
        assert_equal "barcode_mismatch", held_json["hold_reason"]

        complete = service.start(protocol_id: "iv_admixture", order: order).payload
        complete_run(service, complete, order)
        complete_json = complete.as_json
        assert_sanitized_run_json_hash(complete_json)
        assert_equal "complete", complete_json["status"]
        assert_nil complete_json["hold_reason"]
      end

      test "run to_json exposes only status and hold_reason without ordered value substrings" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: probe_iv_order).payload

        refute_ordered_values_in_string(run.to_json)
        parsed = JSON.parse(run.to_json)
        assert_sanitized_run_json_hash(parsed)
        assert_equal "active", parsed["status"]
        assert_nil parsed["hold_reason"]
      end

      test "run as_json with only except or methods cannot widen serialised fields" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: probe_iv_order).payload

        [
          run.as_json(only: %i[status hold_reason expected]),
          run.as_json(except: []),
          run.as_json(methods: %i[inspect current_step]),
          run.as_json(only: :status, methods: :expected_value)
        ].each do |json|
          assert_sanitized_run_json_hash(json)
          refute json.key?("expected"), "as_json options widened with expected"
          refute json.key?(:expected), "as_json options widened with expected"
        end
      end

      test "run json serialisation nested in Hash or Array omits ordered values" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: probe_iv_order).payload

        hash_body = { "run" => run }.to_json
        refute_ordered_values_in_string(hash_body)
        hash_parsed = JSON.parse(hash_body)
        assert_sanitized_run_json_hash(hash_parsed["run"])

        array_body = [ run ].to_json
        refute_ordered_values_in_string(array_body)
        array_parsed = JSON.parse(array_body)
        assert_sanitized_run_json_hash(array_parsed.first)
      end

      test "run yaml serialisation raises TypeError including when nested" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: probe_iv_order).payload

        assert_raises(TypeError) { run.to_yaml }
        assert_raises(TypeError) { YAML.dump(run) }
        assert_raises(TypeError) { YAML.dump({ "run" => run }) }
        assert_raises(TypeError) { YAML.dump([ run ]) }
      end

      test "run marshal serialisation raises TypeError including nested and deep copy idiom" do
        run = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: probe_iv_order).payload

        assert_raises(TypeError) { Marshal.dump(run) }
        assert_raises(TypeError) { Marshal.dump([ run ]) }
        assert_raises(TypeError) { Marshal.dump({ "run" => run }) }
        assert_raises(TypeError) { Marshal.load(Marshal.dump(run)) }
      end

      test "marshal copy cannot escape hold by snapshotting before verification failure" do
        service = TaskProtocolService.new
        order = probe_iv_order
        run = service.start(protocol_id: "iv_admixture", order: order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })

        assert_raises(TypeError) { Marshal.dump(run) }

        result = service.submit(
          run,
          step_id: "scan_drug",
          modality: :barcode,
          value: "00000-0000-00",
          unit: nil
        )

        assert result.failure?
        assert_equal :verification_failed, result.error
        assert_equal :barcode_mismatch, result.extras[:reason]
        assert_equal :held, run.status
        assert_equal :barcode_mismatch, run.hold_reason
        assert_nil run.current_step

        again = service.submit(
          run,
          step_id: "scan_drug",
          modality: :barcode,
          value: SERIAL_PROBE_DRUG_NDC,
          unit: nil
        )

        assert_equal :held, again.error
        assert_equal :held, run.status
        assert_nil run.current_step
      end

      test "start Result to_json never includes ordered NDC or volume probes" do
        result = TaskProtocolService.new.start(protocol_id: "iv_admixture", order: probe_iv_order)

        assert result.success?
        refute_ordered_values_in_string(result.to_json)

        parsed = JSON.parse(result.to_json)
        assert parsed["success"]
        assert_nil parsed["error"]
        assert_kind_of Hash, parsed["payload"]
        assert_sanitized_run_json_hash(parsed["payload"])
      end

      test "submit success Result to_json never includes ordered NDC or volume probes" do
        service = TaskProtocolService.new
        order = probe_iv_order
        run = service.start(protocol_id: "iv_admixture", order: order).payload
        step = run.current_step
        result = submit_step(service, run, step, answer_for_step(step, order))

        assert result.success?
        refute_ordered_values_in_string(result.to_json)

        parsed = JSON.parse(result.to_json)
        assert parsed["success"]
        assert_kind_of Hash, parsed["payload"]
        assert_sanitized_run_json_hash(parsed["payload"])
      end

      # -- Spec contract additions (#397 review round 4) -----------------------

      test "Run.new is not public and raises NoMethodError" do
        assert_raises(NoMethodError) do
          TaskProtocolService::Run.new([], {})
        end
      end

      test "start treats nil or blank protocol_id as unknown_protocol even when definitions include empty-key protocol" do
        empty_key_protocol = {
          "title" => "Empty key slot",
          "steps" => [
            { "id" => "ack", "instruction" => "Acknowledge", "modality" => "confirm" }
          ]
        }
        definitions = {
          "" => empty_key_protocol,
          "mini" => minimal_definitions["mini"]
        }
        service = TaskProtocolService.new(definitions: definitions)

        [ nil, "" ].each do |blank_id|
          result = service.start(protocol_id: blank_id, order: {})
          assert_equal :unknown_protocol, result.error, "protocol_id #{blank_id.inspect}"
          assert_nil result.payload
        end

        symbol_key = {
          :sym_mini => minimal_definitions["mini"]
        }
        symbol_service = TaskProtocolService.new(definitions: symbol_key)
        sym_result = symbol_service.start(protocol_id: :sym_mini, order: {})
        assert sym_result.success?, sym_result.error.inspect
        assert_equal :active, sym_result.payload.status
      end

      test "run instance_values matches as_json and exposes no ordered values" do
        service = TaskProtocolService.new
        order = probe_iv_order

        active = service.start(protocol_id: "iv_admixture", order: order).payload
        assert_equal active.as_json, active.instance_values
        refute_ordered_values_in_probe_collection(active.instance_values.values)

        held = held_probe_run(service, order)
        assert_equal held.as_json, held.instance_values
        refute_ordered_values_in_probe_collection(held.instance_values.values)

        complete = service.start(protocol_id: "iv_admixture", order: order).payload
        complete_run(service, complete, order)
        assert_equal complete.as_json, complete.instance_values
        refute_ordered_values_in_probe_collection(complete.instance_values.values)
      end

      test "submit requires modality to be a Symbol and never invokes caller ==" do
        service = TaskProtocolService.new(definitions: minimal_definitions)
        run = service.start(protocol_id: "mini", order: {}).payload
        probe = CoercingModalityProbe.new

        result = service.submit(
          run,
          step_id: "confirm_only",
          modality: probe,
          value: true,
          unit: nil
        )

        assert_equal :wrong_modality, result.extras[:reason]
        assert_equal :held, run.status
        refute probe.compared?, "modality probe was compared during submit"
      end

      test "numeric submit requires unit to be a String matching the step unit without caller ==" do
        definitions = {
          "vol_only" => {
            "title" => "Volume only",
            "steps" => [
              {
                "id" => "amount",
                "instruction" => "Enter amount",
                "modality" => "numeric_entry",
                "expect" => "volume_ml",
                "unit" => "mL",
                "tolerance_percent" => 5
              }
            ]
          }
        }
        service = TaskProtocolService.new(definitions: definitions)
        run = service.start(protocol_id: "vol_only", order: { "volume_ml" => 10 }).payload
        ml_probe = CoercingUnitProbe.new(display: "mL")

        mismatch = service.submit(
          run,
          step_id: "amount",
          modality: :numeric_entry,
          value: "10",
          unit: ml_probe
        )

        assert_equal :unit_mismatch, mismatch.extras[:reason]
        assert_equal :held, run.status
        refute ml_probe.compared?, "unit probe was compared on mL step"

        run = service.start(protocol_id: "vol_only", order: { "volume_ml" => 10 }).payload
        liter_probe = CoercingUnitProbe.new(display: "L")

        liter_result = service.submit(
          run,
          step_id: "amount",
          modality: :numeric_entry,
          value: "10",
          unit: liter_probe
        )

        assert_equal :unit_mismatch, liter_result.extras[:reason]
        refute liter_probe.compared?
      end

      test "concurrent submits on same barcode step cannot succeed and hold from mismatch simultaneously" do
        service = TaskProtocolService.new
        run = service.start(protocol_id: "iv_admixture", order: iv_order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        assert_equal "scan_drug", run.current_step.id

        entered = Queue.new
        release = Queue.new
        results = {}
        results_mutex = Mutex.new

        thread_a = Thread.new do
          value = PausingBarcodeValue.new(SYNTHETIC_DRUG_NDC, entered: entered, release: release)
          result = service.submit(
            run,
            step_id: "scan_drug",
            modality: :barcode,
            value: value,
            unit: nil
          )
          results_mutex.synchronize { results[:a] = result }
        end

        pause_reached = entered.pop(timeout: 5)
        assert pause_reached, "thread A did not reach present_text? strip within timeout"

        thread_b = Thread.new do
          result = service.submit(
            run,
            step_id: "scan_drug",
            modality: :barcode,
            value: "00000-9999-99",
            unit: nil
          )
          results_mutex.synchronize { results[:b] = result }
        end

        thread_b.join(0.5)
        release << true
        assert thread_a.join(5), "thread A did not finish within timeout"
        assert thread_b.join(5), "thread B did not finish within timeout"

        result_a = results.fetch(:a)
        result_b = results.fetch(:b)

        refute result_a.success? && result_b.error == :verification_failed,
               "must not allow a successful correct scan while a concurrent mismatch reports verification_failed"

        if result_b.error == :verification_failed
          assert result_a.failure?, "held run from mismatch must not leave concurrent correct scan successful"
          assert_equal :held, run.status
          assert_equal :barcode_mismatch, run.hold_reason
        end

        if result_a.success?
          refute_equal :verification_failed, result_b.error,
                        "after correct scan advances, concurrent mismatch must not verify as failure"
          assert_equal :active, run.status
          assert_equal "draw_volume", run.current_step.id
        end
      end

      private

      def probe_iv_order(overrides = {})
        {
          "drug_ndc" => SERIAL_PROBE_DRUG_NDC,
          "diluent_ndc" => SERIAL_PROBE_DILUENT_NDC,
          "drug_volume_ml" => SERIAL_PROBE_VOLUME
        }.merge(overrides.transform_keys(&:to_s))
      end

      def refute_ordered_values_in_string(string, message = nil)
        ORDERED_VALUE_PROBES.each do |probe|
          refute_includes string, probe, message || "leaked ordered value #{probe}"
        end
      end

      def refute_ordered_values_in_probe_collection(values)
        values.each do |value|
          next unless value.is_a?(String)

          refute_ordered_values_in_string(value)
        end
      end

      def assert_sanitized_run_json_hash(json)
        assert_kind_of Hash, json
        assert_equal %w[hold_reason status], json.keys.sort
      end

      def held_probe_run(service, order)
        run = service.start(protocol_id: "iv_admixture", order: order).payload
        submit_step(service, run, run.current_step, { modality: :confirm, value: true, unit: nil })
        service.submit(
          run,
          step_id: "scan_drug",
          modality: :barcode,
          value: "00000-0000-00",
          unit: nil
        )
        run
      end

      def duplicate_mapping_keys_in_psych_ast(path)
        duplicates = []
        walk = lambda do |node|
          return unless node

          case node
          when Psych::Nodes::Stream, Psych::Nodes::Document
            node.children.each { |child| walk.call(child) }
          when Psych::Nodes::Mapping
            seen = []
            node.children.each_slice(2) do |key_node, value_node|
              if key_node.is_a?(Psych::Nodes::Scalar)
                key = key_node.value
                duplicates << key if seen.include?(key)
                seen << key
              end
              walk.call(value_node)
            end
          when Psych::Nodes::Sequence
            node.children.each { |child| walk.call(child) }
          end
        end
        walk.call(Psych.parse_file(path))
        duplicates.uniq
      end
    end
  end
end
