# frozen_string_literal: true

module Lakeraven
  module EHR
    module FHIR
      # US Core Patient.communication for one Patient serialization.
      #
      # Patient#languages_on_file performs the gateway read, once per Patient.
      # A positive Integer DFN is required; a digit String with no leading
      # zero is accepted when that is the value that arrives. One entry per
      # distinct language IEN, ordered primary, then preferred, then others
      # as on file. The language is the RPMS name as text. No BCP-47 code is
      # invented. preferred: true is set only on the recorded preferred
      # language. patient-interpreterRequired is true for "Y", false for "N",
      # and omitted for "U", nil, or anything else. A failed, skipped, or
      # unusable read omits the communication list and the interpreter
      # extension.
      class PatientCommunication
        INTERPRETER_URL = "http://hl7.org/fhir/StructureDefinition/patient-interpreterRequired"
        INTERPRETER = { "Y" => true, "N" => false }.freeze

        class << self
          # The reply Hash, or nil when there is no read, the read fails, or
          # the reply is unusable. The caller caches nil. {} is nothing on file.
          def read(patient)
            dfn = readable_dfn(patient.dfn)
            return unless dfn

            accept(PatientProfileGateway.languages(dfn))
          rescue ::RpmsRpc::Error, IOError, SystemCallError => error
            warn_read(error.class.name)
          end

          private

          # A positive Integer, or a digit String with no leading zero.
          # Anything else is not a DFN and is not logged.
          def readable_dfn(value)
            case value
            when Integer then value if value.positive?
            when String then value.to_i if value.match?(/\A[1-9]\d*\z/)
            end
          end

          def accept(reply)
            return warn_read("malformed reply") unless usable_reply?(reply)

            {
              primary: reply[:primary],
              preferred: reply[:preferred],
              interpreter: reply[:interpreter],
              others: reply.fetch(:others, [])
            }
          end

          def usable_reply?(reply)
            reply.is_a?(Hash) && reply.keys.all?(Symbol) && listed_others?(reply)
          end

          # {} is nothing on file. Any other reply has to list others as an
          # Array; a missing or non-array others is a malformed reply.
          def listed_others?(reply)
            reply.empty? || reply[:others].is_a?(Array)
          end

          # The class name, or "malformed reply". Never the message, the DFN,
          # the patient's name, or a language.
          def warn_read(kind)
            Rails.logger.warn("PatientSerializer: languages read failed (#{kind}); omitting communication")
            nil
          end
        end

        def initialize(patient, read: true)
          @p = patient
          @read = read
        end

        def entries
          rows.map { |row| entry_for(row) }
        end

        def extensions
          value = interpreter_value
          return [] if value.nil?

          [ { url: INTERPRETER_URL, valueBoolean: value } ]
        end

        private

        def on_file
          return @on_file if defined?(@on_file)

          @on_file = @read ? @p.languages_on_file : nil
        end

        # Primary, then preferred, then others in file order. A repeated IEN
        # keeps the earlier row, including when the primary row is unusable.
        def rows
          data = on_file
          return [] unless data.is_a?(Hash)

          seen = {}
          [ data[:primary], data[:preferred], *data[:others] ].filter_map { |row| keep(row, seen) }
        end

        def keep(row, seen)
          return unless usable_row?(row)
          return if seen[row[:ien]]

          seen[row[:ien]] = true
          row
        end

        # A language row is a Hash with a positive Integer :ien and a
        # usable name. Anything else is dropped; nothing is scrubbed or
        # guessed. Preferred-IEN lookup uses this same check.
        def usable_row?(row)
          row.is_a?(Hash) && positive_ien?(row[:ien]) && language_name?(row[:name])
        end

        def positive_ien?(ien)
          ien.is_a?(Integer) && ien.positive?
        end

        # Valid encoding first. present? raises ArgumentError on an
        # invalid byte sequence, so that row is dropped, not repaired.
        def language_name?(name)
          name.is_a?(String) && name.valid_encoding? && name.present?
        end

        # A copy, so the emitted text is not the cached reply's String.
        def entry_for(row)
          entry = { language: { text: row[:name].dup } }
          entry[:preferred] = true if row[:ien] == preferred_ien
          entry
        end

        def preferred_ien
          return @preferred_ien if defined?(@preferred_ien)

          @preferred_ien = recorded_preferred_ien
        end

        def recorded_preferred_ien
          preferred = on_file.is_a?(Hash) ? on_file[:preferred] : nil
          preferred[:ien] if usable_row?(preferred)
        end

        def interpreter_value
          return unless on_file.is_a?(Hash)

          INTERPRETER[on_file[:interpreter]]
        end
      end
    end
  end
end
