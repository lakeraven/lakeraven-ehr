# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # AuditEventQuery is the filtering, ordering and paging of
    # AuditEventsController#index, taken out of the controller (#263). The
    # controller's authorization scope comes in as the base scope; the query
    # narrows it and never widens it.
    class AuditEventQueryTest < ActiveSupport::TestCase
      setup do
        AuditEvent.delete_all
        @base_time = Time.zone.parse("2026-01-01 12:00:00")
      end

      # -- patient narrowing ------------------------------------------------

      test "patient_dfn narrows to Patient-typed rows with that identifier" do
        own = row!(type: "Patient", id: "5")
        row!(type: "Encounter", id: "5")
        row!(type: "AmendmentRequest", id: "5")
        row!(type: "Patient", id: "6")

        result = query(AuditEvent.all, patient_dfn: "5").relation

        assert_equal [ own.id ], result.pluck(:id)
      end

      test "patient_dfn is compared as a string" do
        own = row!(type: "Patient", id: "5")

        assert_equal [ own.id ], query(AuditEvent.all, patient_dfn: 5).relation.pluck(:id)
      end

      test "a nil patient_dfn leaves the scope unchanged" do
        rows = [ row!(type: "Patient", id: "5"), row!(type: "Encounter", id: "9"), row!(type: "Practitioner", id: nil) ]

        assert_equal rows.map(&:id).sort, query(AuditEvent.all).relation.pluck(:id).sort
      end

      test "an empty patient_dfn matches nothing" do
        row!(type: "Patient", id: "5")
        row!(type: "Encounter", id: "9")

        assert_empty query(AuditEvent.all, patient_dfn: "").relation
        assert_equal 0, query(AuditEvent.all, patient_dfn: "").total
      end

      test "the query never returns a row outside the base scope" do
        row!(type: "Patient", id: "7")
        row!(type: "Patient", id: "8")

        scoped = AuditEvent.where(entity_identifier: "7")
        assert_empty query(scoped, patient_dfn: "8").relation
        assert_empty query(scoped, patient_dfn: "8").page
        assert_equal 0, query(scoped, patient_dfn: "8").total
      end

      test "an empty base scope stays empty whatever is asked" do
        row!(type: "Patient", id: "7")

        assert_empty query(AuditEvent.none).relation
        assert_empty query(AuditEvent.none, patient_dfn: "7").page
        assert_equal 0, query(AuditEvent.none, patient_dfn: "7").total
      end

      test "a base scope without patient_dfn returns exactly the base scope" do
        inside = row!(type: "Patient", id: "7")
        row!(type: "Patient", id: "8")

        scoped = AuditEvent.where(entity_identifier: "7")
        assert_equal [ inside.id ], query(scoped).page.map(&:id)
        assert_equal 1, query(scoped).total
      end

      # -- order ------------------------------------------------------------

      test "the default order is created_at then id, both ascending" do
        assert_equal({ created_at: :asc, id: :asc }, query(AuditEvent.all).order)
        assert_equal %i[created_at id], query(AuditEvent.all).order.keys
      end

      test "date descending keeps the id tie-break ascending" do
        order = query(AuditEvent.all, sort: [ [ "date", true ] ]).order

        assert_equal({ created_at: :desc, id: :asc }, order)
        assert_equal %i[created_at id], order.keys
      end

      test "date ascending is the default order" do
        assert_equal({ created_at: :asc, id: :asc }, query(AuditEvent.all, sort: [ [ "date", false ] ]).order)
      end

      test "_id descending comes first and created_at is appended" do
        order = query(AuditEvent.all, sort: [ [ "_id", true ] ]).order

        assert_equal({ id: :desc, created_at: :asc }, order)
        assert_equal %i[id created_at], order.keys
      end

      test "sort keys keep the given order" do
        order = query(AuditEvent.all, sort: [ [ "_id", false ], [ "date", true ] ]).order

        assert_equal({ id: :asc, created_at: :desc }, order)
        assert_equal %i[id created_at], order.keys
      end

      test "an unknown sort name raises KeyError" do
        assert_raises(KeyError) { query(AuditEvent.all, sort: [ [ "agent", false ] ]).order }
      end

      test "the page is oldest first with id breaking ties" do
        late = row!(type: "Patient", id: "1", at: @base_time + 2.minutes)
        tie_a = row!(type: "Patient", id: "1", at: @base_time)
        tie_b = row!(type: "Patient", id: "1", at: @base_time)
        middle = row!(type: "Patient", id: "1", at: @base_time + 1.minute)

        assert_equal [ tie_a.id, tie_b.id, middle.id, late.id ], query(AuditEvent.all).page.map(&:id)
      end

      test "date descending pages newest first with id ascending on ties" do
        early = row!(type: "Patient", id: "1", at: @base_time)
        tie_a = row!(type: "Patient", id: "1", at: @base_time + 1.minute)
        tie_b = row!(type: "Patient", id: "1", at: @base_time + 1.minute)

        page = query(AuditEvent.all, sort: [ [ "date", true ] ]).page

        assert_equal [ tie_a.id, tie_b.id, early.id ], page.map(&:id)
      end

      test "_id descending pages highest id first regardless of time" do
        first = row!(type: "Patient", id: "1", at: @base_time + 5.minutes)
        second = row!(type: "Patient", id: "1", at: @base_time)
        third = row!(type: "Patient", id: "1", at: @base_time + 1.minute)

        page = query(AuditEvent.all, sort: [ [ "_id", true ] ]).page

        assert_equal [ third.id, second.id, first.id ], page.map(&:id)
      end

      # -- paging and total -------------------------------------------------

      test "page is an ActiveRecord relation" do
        assert_kind_of ActiveRecord::Relation, query(AuditEvent.all).page
      end

      test "offset and count cut the page from the ordered match set" do
        rows = 5.times.map { |i| row!(type: "Patient", id: "1", at: @base_time + i.minutes) }

        page = query(AuditEvent.all, offset: 1, count: 2).page

        assert_equal rows[1, 2].map(&:id), page.map(&:id)
      end

      test "an offset past the end is an empty page" do
        3.times { |i| row!(type: "Patient", id: "1", at: @base_time + i.minutes) }

        assert_empty query(AuditEvent.all, offset: 10, count: 2).page
      end

      test "count 0 gives an empty page while total is the full count" do
        3.times { |i| row!(type: "Patient", id: "1", at: @base_time + i.minutes) }

        q = query(AuditEvent.all, offset: 0, count: 0)
        assert_empty q.page
        assert_equal 3, q.total
      end

      test "total counts the whole narrowed match set, not the page" do
        4.times { |i| row!(type: "Patient", id: "5", at: @base_time + i.minutes) }
        row!(type: "Encounter", id: "5")
        row!(type: "Patient", id: "6")

        q = query(AuditEvent.all, patient_dfn: "5", offset: 1, count: 2)
        assert_equal 2, q.page.to_a.length
        assert_equal 4, q.total
      end

      test "defaults are offset 0 and count 50" do
        55.times { |i| row!(type: "Patient", id: "1", at: @base_time + i.seconds) }

        q = query(AuditEvent.all)
        assert_equal 50, q.page.to_a.length
        assert_equal 55, q.total
      end

      private

      def query(scope, **options)
        AuditEventQuery.new(scope, **options)
      end

      def row!(type:, id:, at: @base_time)
        AuditEvent.create!(
          event_type: "rest", action: "R", outcome: "0",
          entity_type: type, entity_identifier: id,
          created_at: at
        )
      end
    end
  end
end
