# frozen_string_literal: true

require "rpms_rpc/api/clinical_review"

module Lakeraven
  module EHR
    # That the patient's allergy list was reviewed on a visit, filed through
    # RPMS's own BGOVUPD SET as VueCentric files it (RpmsRpc::ClinicalReview):
    # V UPDATED/REVIEWED (#9000010.54), action ALLERGY LIST REVIEWED, by the
    # connection's signed-on user. The app keeps no copy.
    #
    # last_allergy_review reads it back, read only: the patient's visits from
    # BEHOENCX VISITLST (EncounterGateway.visits), then each visit's V
    # UPDATED/REVIEWED rows from BGOVUPD GET (RpmsRpc::ClinicalReview.for_visit),
    # newest visit first, stopping at the first visit with an ALLERGY LIST
    # REVIEWED row. An answer that cannot be trusted raises UnusableAnswer
    # (its message carries no RPMS data); broker errors are not rescued here.
    #
    # At most MAX_VISITS_READ visits are read: each is one BGOVUPD GET, made on
    # every chart view. Past that bound with no review found, the status is
    # unknown (UnusableAnswer), never "not reviewed".
    #
    # VISITLST does not list visits with no clinic location (PCC data entry's
    # event visits, APCDAALG), so a review filed on one is not seen here; a
    # patient-wide read (GET^BGOVUPD's AE mode) would need an rpms-rpc API.
    # So nil (none of the listed visits has a review) is not "not reviewed":
    # the chart shows nil as "could not be read".
    #
    # "Last" is the review on the newest visit that has one (BGOVUPD GET with a
    # visit IEN reads that visit's AD index), so a review filed later on an
    # older open visit is not compared: the date shown can understate recency,
    # never overstate it.
    class ClinicalReviewGateway
      # RPMS answered, but with something the review cannot be read from.
      class UnusableAnswer < StandardError; end

      MAX_VISITS_READ = 50

      ACTION_FORM = /\A\d+~(.+)\z/
      private_constant :ACTION_FORM

      def self.allergies_reviewed(dfn, visit_ien)
        CapabilityGuard.ensure!(:pcc_screens)
        ::RpmsRpc::ClinicalReview.record(dfn, visit_ien, action: ::RpmsRpc::ClinicalReview::ALLERGY_LIST_REVIEWED)
      end

      # { visit_ien:, visit_date:, reviewed_at:, reviewed_by:, location: } for
      # the newest visit that has an ALLERGY LIST REVIEWED row (the last such
      # row of that visit), or nil when none of the visits has one. Raises
      # UnusableAnswer when none of the newest MAX_VISITS_READ has one and
      # there are more visits than that.
      def self.last_allergy_review(dfn)
        CapabilityGuard.ensure!(:pcc_screens)
        visits = EncounterGateway.visits(dfn)
        raise UnusableAnswer, "visit list was not a list" unless visits.is_a?(Array)

        visits.first(MAX_VISITS_READ).each do |visit|
          visit_ien = visit_ien_of(visit)
          review = allergy_review_row(::RpmsRpc::ClinicalReview.for_visit(dfn, visit_ien))
          return review_summary(visit, visit_ien, review) if review
        end
        raise UnusableAnswer, "no review in the newest visits read; older visits not read" if visits.size > MAX_VISITS_READ

        nil
      end

      def self.visit_ien_of(visit)
        raise UnusableAnswer, "visit row was not a hash" unless visit.is_a?(Hash)

        ien = visit[:visit_ien]
        ien = Integer(ien, 10) if ien.is_a?(String) && ien.match?(/\A[1-9]\d*\z/)
        raise UnusableAnswer, "visit row had no usable visit_ien" unless ien.is_a?(Integer) && ien.positive?

        ien
      end
      private_class_method :visit_ien_of

      # Validates every row, then answers the last allergy review row (or nil).
      def self.allergy_review_row(rows)
        raise UnusableAnswer, "review answer was not a list" unless rows.is_a?(Array)

        rows.select { |row| allergy_review?(row) }.last
      end
      private_class_method :allergy_review_row

      def self.allergy_review?(row)
        raise UnusableAnswer, "review row was not a hash" unless row.is_a?(Hash)

        ien = row[:ien]
        raise UnusableAnswer, "review row had no usable ien" unless ien.is_a?(Integer) && ien.positive?

        match = ACTION_FORM.match(row[:action].to_s)
        raise UnusableAnswer, "review row had an unusable action" unless match

        match[1] == "ALLERGY LIST REVIEWED"
      end
      private_class_method :allergy_review?

      # Who and when: PCC data entry (ALR1^APCDAALG) files the reviewer in
      # ENCOUNTER PROVIDER (1204) and the review date in EVENT DATE (1201),
      # while 1.02/1.01 are the clerk and the keying date. VueCentric's BGOVUPD
      # SET sets 1204 = 1.02 = the signed-on user, so either source reads true.
      def self.review_summary(visit, visit_ien, row)
        who = first_present(row[:encounter_provider], row[:entered_by])
        at = first_present(row[:event_at], row[:entered_at])
        visit_date = row[:visit_date].to_s
        if who.nil? || at.nil? || visit_date.strip.empty?
          raise UnusableAnswer, "allergy review row lacked its date, reviewer or visit date"
        end

        { visit_ien: visit_ien, visit_date: row[:visit_date], reviewed_at: at,
          reviewed_by: who, location: visit[:location] }
      end
      private_class_method :review_summary

      def self.first_present(*values)
        values.map(&:to_s).find { |value| !value.strip.empty? }
      end
      private_class_method :first_present
    end
  end
end
