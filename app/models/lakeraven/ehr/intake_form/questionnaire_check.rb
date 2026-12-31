# frozen_string_literal: true

module Lakeraven
  module EHR
    class IntakeForm
      module QuestionnaireCheck
        module_function

        def call!(questionnaire)
          refuse!("Questionnaire is required") unless questionnaire.is_a?(Hash)
          refuse!("resourceType must be Questionnaire") unless questionnaire["resourceType"] == "Questionnaire"
          items = questionnaire["item"]
          refuse!("Questionnaire item is required") unless items.is_a?(Array) && items.any?

          seen = {}
          items.each_with_index { |item, i| check_item!(item, i, seen) }
        end

        def check_item!(item, index, seen)
          pos = (index + 1).to_s
          refuse!("item #{pos} is invalid") unless item.is_a?(Hash)
          label = present_string?(item["linkId"]) ? item["linkId"] : pos
          refuse!("item #{label} needs a linkId") unless present_string?(item["linkId"])
          refuse!("item #{label} is duplicated") if seen[item["linkId"]]
          seen[item["linkId"]] = true
          refuse!("item #{label} needs text") unless present_string?(item["text"])
          refuse!("item #{label} has nested items") if item.key?("item")
          refuse!("item #{label} has an unsupported type") unless IntakeForm::TYPES.include?(item["type"])
          check_choice!(item, label) if item["type"] == "choice"
        end

        def check_choice!(item, label)
          options = item["answerOption"]
          refuse!("item #{label} needs answerOption") unless options.is_a?(Array) && options.any?
          options.each { |opt| refuse!("item #{label} has an unrenderable option") unless renderable?(opt) }
        end

        def renderable?(option)
          return false unless option.is_a?(Hash)
          return true if present_string?(option["valueString"]) || option["valueInteger"].is_a?(Integer) || present_string?(option["valueDate"])

          coding = option["valueCoding"]
          coding.is_a?(Hash) && (present_string?(coding["display"]) || present_string?(coding["code"]))
        end

        def present_string?(value) = value.is_a?(String) && value.strip.present?
        def refuse!(message) = raise(IntakeForm::Refused, message)
      end
    end
  end
end
