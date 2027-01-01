# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # FHIR R4 token search (#1020): one value of a token parameter, matched
      # against a coding's system and code.
      #
      # A value is code, system|code, |code (no system) or system| (any code
      # in that system). parse_list splits a comma-separated OR of those.
      class TokenSearch
        # One value, or nil when it is not a token.
        def self.parse(text)
          return nil unless text.is_a?(String)
          return nil if text.empty? || text == "|"

          return new(nil, text) unless text.include?("|")

          system, code = text.split("|", 2)
          new(system, code.presence)
        end

        # Comma-separated values (OR), or nil when any member is missing or
        # not a token. Whitespace around members is ignored.
        def self.parse_list(text)
          return nil unless text.is_a?(String)

          parsed = text.split(",", -1).map { |member| parse(member.strip) }
          parsed if parsed.any? && parsed.none?(&:nil?)
        end

        def initialize(system, code)
          @system = system
          @code = code
        end

        # nil system or code on this token does not constrain that side;
        # "" is the explicit no-system of |code.
        def matches?(system, code)
          (@code.nil? || code == @code) &&
            (@system.nil? || system.to_s == @system)
        end
      end
    end
  end
end
