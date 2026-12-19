# frozen_string_literal: true

module Lakeraven
  module EHR
    # The filtering, ordering and paging of GET /AuditEvent. The base scope is
    # the controller's already-authorized scope (scoped_events); this only
    # narrows it.
    class AuditEventQuery
      # The column each declared _sort parameter (FHIR::SearchCapabilities)
      # orders by.
      SORT_COLUMNS = { "_id" => :id, "date" => :created_at }.freeze

      # FHIR type these rows are attributed to for a patient. Audit writes set
      # entity_type from the accessed resource's FHIR type, so a row directly
      # about a patient carries "Patient".
      PATIENT_ENTITY_TYPE = "Patient"

      DEFAULT_COUNT = 50

      # sort is a list of [name, descending] pairs, in the order given.
      def initialize(scope, patient_dfn: nil, sort: [], offset: 0, count: DEFAULT_COUNT)
        @scope = scope
        @patient_dfn = patient_dfn
        @sort = sort
        @offset = offset
        @count = count
      end

      # `patient_dfn` narrows to the rows recorded against that patient: the
      # same provably-attributable rows a token bound to it sees. entity_identifier
      # is a promiscuous column — patient DFNs, amendment ids, encounter iens and
      # class names all live in it — so the narrowing keys on entity TYPE as
      # well, or foreign-namespace rows would match by numeric collision.
      def relation
        return @scope if @patient_dfn.nil?

        @scope.where(entity_type: PATIENT_ENTITY_TYPE, entity_identifier: @patient_dfn.to_s)
      end

      # Oldest first by default, so paging is stable. Every read of this
      # endpoint writes an audit row of its own, so newest-first shifted every
      # later page by one per request and a client walking the pages saw a row
      # twice. In write order a new row lands after the last page and the pages
      # already walked do not move. `_sort=-date` asks for newest-first and
      # takes that shift. id breaks ties between rows written in the same
      # instant.
      def order
        order = @sort.to_h { |name, descending| [ SORT_COLUMNS.fetch(name), descending ? :desc : :asc ] }
        order[:created_at] ||= :asc
        order[:id] ||= :asc
        order
      end

      # Paged and sorted in the query, not in memory: the audit log only grows.
      def page
        relation.order(order).offset(@offset).limit(@count)
      end

      # The whole narrowed match set, not the page.
      def total
        relation.count
      end
    end
  end
end
