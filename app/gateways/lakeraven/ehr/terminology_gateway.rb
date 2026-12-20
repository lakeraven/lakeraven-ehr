# frozen_string_literal: true

require "rpms_rpc/api/terminology"

module Lakeraven
  module EHR
    # SNOMED CT from RPMS's own terminology package, IHS Standard
    # Terminology (BSTS), through RpmsRpc::Terminology (ADR 0018: RPMS is
    # the first source). Every read answers from the server's local BSTS
    # copy; none reaches out to a remote terminology service.
    #
    # A refused or failed read raises the gem's error, so a page says RPMS
    # did not answer rather than showing an empty list. An empty list means
    # BSTS holds no match.
    class TerminologyGateway
      SEARCH_LIMIT = 25
      WORD_LIMIT = 10

      # The words BSTS's terms hold that start with +text+'s last word, for
      # the "words that match" hint beside a search.
      def self.words_starting(text, via: default_provider)
        word = text.to_s.split.last.to_s
        return [] if word.empty? || word.include?("^")

        via.type_ahead(word, max: WORD_LIMIT)
      end

      # What a search found: the grouped concepts, and whether BSTS may have
      # more matches than it answered.
      Search = Data.define(:concepts, :may_have_more)

      # SNOMED CT concepts whose terms match +text+, one entry per concept in
      # the order each first appears, each with its ICD-10-CM codes and the
      # distinct terms that matched, in reply order:
      # [{ concept_id:, dts_id:, fsn:, preferred_term:, icd: [], terms: [] }].
      #
      # BSTS answers at most SEARCH_LIMIT rows, one per matching term, so a
      # full reply may have been cut off (+may_have_more+). A row joins an
      # earlier entry only when its concept id and dts id are present and its
      # concept id, dts id, fsn, icd and preferred term all equal that
      # entry's; otherwise it starts its own entry. A blank term is not listed.
      def self.search(text, via: default_provider)
        rows = via.search(text, max: SEARCH_LIMIT)
        concepts = rows.each_with_object([]) do |row, entries|
          entry = entries.find { |e| same_concept?(e, row) }
          if entry
            add_term(entry, row[:term])
          else
            entries << { concept_id: row[:concept_id], dts_id: row[:dts_id], fsn: row[:fsn],
                         preferred_term: row[:preferred_term], icd: row[:icd], terms: [] }
            add_term(entries.last, row[:term])
          end
        end
        Search.new(concepts: concepts, may_have_more: rows.size >= SEARCH_LIMIT)
      end

      def self.add_term(entry, term)
        entry[:terms] << term if term.present? && !entry[:terms].include?(term)
      end
      private_class_method :add_term

      def self.same_concept?(entry, row)
        row[:concept_id].present? && row[:dts_id].present? &&
          %i[concept_id dts_id fsn icd preferred_term].all? { |key| entry[key] == row[key] }
      end
      private_class_method :same_concept?

      # One concept's detail by its BSTS concept number (+dts_id+ from a
      # search), or nil when BSTS has no such concept.
      def self.concept(dts_id, via: default_provider)
        via.concept(dts_id)
      end

      # Text BSTS can be asked about: a search splits on "|" and "^".
      def self.searchable?(text)
        value = text.to_s.strip
        !value.empty? && value.length <= 80 && !value.match?(/[|^]/)
      end

      def self.default_provider
        ::RpmsRpc::Terminology
      end
    end
  end
end
