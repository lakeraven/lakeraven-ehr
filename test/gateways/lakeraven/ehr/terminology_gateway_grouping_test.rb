# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/captured_bsts_search_replies"

module Lakeraven
  module EHR
    # Find a diagnosis (#1307): BSTS SNOMED SEARCH answers one row per matching
    # term, so a concept with four synonyms comes back four times, and RPMS
    # itself repeats some rows. The gateway answers one entry per concept.
    class TerminologyGatewayGroupingTest < ActiveSupport::TestCase
      # Records what it was asked and answers the rows it was given.
      class Recorder
        attr_reader :asked

        def initialize(rows) = @rows = rows

        def search(text, **options)
          @asked = [ text, options ]
          @rows
        end
      end

      class Failing
        def search(*, **) = raise(RpmsRpc::Client::RpcError, "RPMS did not answer")
      end

      def row(term, concept_id: "44054006", dts_id: "44054", fsn: "Diabetes mellitus type 2 (disorder)", icd: [ "E11.9" ], description_id: nil, preferred_term: "Diabetes type 2")
        { description_id: description_id || "D-#{term}", term: term, preferred_term: preferred_term, concept_id: concept_id,
          dts_id: dts_id, fsn: fsn, icd: icd }
      end

      setup do
        @original_client = RpmsRpc.configuration.client
        RpmsStandIn.install!
      end

      teardown do
        RpmsStandIn.reset!
        RpmsRpc.configure { |c| c.client = @original_client }
      end

      test "the real RPC's reply for diabetes repeats a concept on two rows with different description ids" do
        RpmsStandIn.connection.replay("BSTS SNOMED SEARCH", CapturedBstsSearchReplies.diabetes_lines)
        rows = RpmsRpc::Terminology.search("diabetes", max: TerminologyGateway::SEARCH_LIMIT)
        repeats = rows.select { |r| r[:concept_id] == "771000119108" }
        assert_equal 2, repeats.size
        assert_equal 2, repeats.map { |r| r[:description_id] }.uniq.size
        assert_equal 25, rows.size
      end

      test "the captured diabetes reply groups into one entry per concept" do
        RpmsStandIn.connection.replay("BSTS SNOMED SEARCH", CapturedBstsSearchReplies.diabetes_lines)
        search = TerminologyGateway.search("diabetes")
        assert_kind_of TerminologyGateway::Search, search
        assert search.may_have_more
        concepts = search.concepts
        assert_equal 16, concepts.size
        assert_equal concepts.map { |c| c[:concept_id] }.uniq, concepts.map { |c| c[:concept_id] }

        type2 = concepts.select { |c| c[:concept_id] == "44054006" }
        assert_equal 1, type2.size
        assert_equal "Diabetes mellitus type 2 (disorder)", type2.first[:fsn]
        assert_equal [ "E11.9" ], type2.first[:icd]
        assert_equal [ "Diabetes type 2", "Diabetes mellitus type II", "Diabetes mellitus - adult onset", "Diabetes mellitus type 2" ],
                     type2.first[:terms]

        kidney = concepts.select { |c| c[:concept_id] == "771000119108" }
        assert_equal 1, kidney.size
        assert_equal [ "Diabetes type 2 with kidney disease" ], kidney.first[:terms]
        assert_equal [ "E11.22", "N18.9" ], kidney.first[:icd]
      end

      test "it still asks the provider for SEARCH_LIMIT rows" do
        via = Recorder.new([])
        TerminologyGateway.search("diabetes", via: via)
        assert_equal [ "diabetes", { max: TerminologyGateway::SEARCH_LIMIT } ], via.asked
      end

      test "an entry carries the rows' own values and the matched terms in reply order" do
        via = Recorder.new([ row("B term"), row("A term") ])
        entry = TerminologyGateway.search("term", via: via).concepts.first
        assert_equal %i[concept_id dts_id fsn icd preferred_term terms], entry.keys.sort
        assert_equal "44054006", entry[:concept_id]
        assert_equal "44054", entry[:dts_id]
        assert_equal "Diabetes type 2", entry[:preferred_term]
        assert_equal [ "B term", "A term" ], entry[:terms]
      end

      test "concepts keep the order each first appears" do
        via = Recorder.new([ row("a", concept_id: "2", dts_id: "20"), row("b", concept_id: "1", dts_id: "10"), row("c", concept_id: "2", dts_id: "20") ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal %w[2 1], result.map { |c| c[:concept_id] }
        assert_equal %w[a c], result.first[:terms]
      end

      test "the same term twice under different description ids is listed once" do
        via = Recorder.new([ row("Same", description_id: "T1"), row("Same", description_id: "6121") ])
        result = TerminologyGateway.search("same", via: via).concepts
        assert_equal 1, result.size
        assert_equal [ "Same" ], result.first[:terms]
      end

      test "a row with a blank concept id is never merged" do
        via = Recorder.new([ row("one", concept_id: ""), row("two", concept_id: ""), row("three", concept_id: nil) ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 3, result.size
        assert_equal [ [ "one" ], [ "two" ], [ "three" ] ], result.map { |c| c[:terms] }
      end

      test "a row whose dts id differs from the earlier one for its concept is not merged" do
        via = Recorder.new([ row("one"), row("two", dts_id: "99999") ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 2, result.size
        assert_equal [ [ "one" ], [ "two" ] ], result.map { |c| c[:terms] }
        assert_equal "99999", result.last[:dts_id]
      end

      test "a row whose fsn differs from the earlier one for its concept is not merged" do
        via = Recorder.new([ row("one"), row("two", fsn: "Another name (disorder)") ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 2, result.size
        assert_equal "Another name (disorder)", result.last[:fsn]
      end

      test "a row whose icd codes differ from the earlier one for its concept is not merged" do
        via = Recorder.new([ row("one"), row("two", icd: [ "E11.22" ]) ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 2, result.size
        assert_equal [ "E11.9" ], result.first[:icd]
        assert_equal [ "E11.22" ], result.last[:icd]
      end

      test "may_have_more is false for a short reply and true at SEARCH_LIMIT rows" do
        short = TerminologyGateway.search("x", via: Recorder.new([ row("a"), row("b") ]))
        assert_equal false, short.may_have_more
        full_rows = (1..TerminologyGateway::SEARCH_LIMIT).map { |n| row("t#{n}", concept_id: n.to_s, dts_id: n.to_s) }
        full = TerminologyGateway.search("x", via: Recorder.new(full_rows))
        assert_equal true, full.may_have_more
        under = TerminologyGateway.search("x", via: Recorder.new(full_rows.first(TerminologyGateway::SEARCH_LIMIT - 1)))
        assert_equal false, under.may_have_more
      end

      test "rows of one concept id with a blank dts id are never merged" do
        via = Recorder.new([ row("one", dts_id: nil), row("two", dts_id: nil) ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 2, result.size
        assert_equal [ [ "one" ], [ "two" ] ], result.map { |c| c[:terms] }
      end

      test "rows differing only in preferred term are not merged" do
        via = Recorder.new([ row("one"), row("two", preferred_term: "Another preferred term") ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 2, result.size
        assert_equal "Another preferred term", result.last[:preferred_term]
      end

      test "a blank term adds no term to an entry" do
        via = Recorder.new([ row("Same concept term"), row(nil), row("") ])
        result = TerminologyGateway.search("x", via: via).concepts
        assert_equal 1, result.size
        assert_equal [ "Same concept term" ], result.first[:terms]
      end

      test "a lone row with a nil term is one entry with no terms" do
        result = TerminologyGateway.search("x", via: Recorder.new([ row(nil) ])).concepts
        assert_equal 1, result.size
        assert_equal [], result.first[:terms]
      end

      test "an error from the provider propagates" do
        assert_raises(RpmsRpc::Client::RpcError) { TerminologyGateway.search("x", via: Failing.new) }
      end
    end
  end
end
