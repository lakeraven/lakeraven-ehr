# frozen_string_literal: true

module Lakeraven
  module EHR
    # Banner data for layout pages. Patient demographics and allergies are
    # authorized separately. Allergies are displayed only from what the
    # egress filter returned. If the patient record itself cannot be loaded,
    # nothing clinical is shown — there is no one to attach a list to.
    class PatientBannerLoader
      def initialize(dfn:, can_read:, filter:)
        @dfn = dfn
        @can_read = can_read
        @filter = filter
      end

      def load
        patient = resolve_patient
        # Allergy names only appear on a banner that also shows who they
        # belong to. No identity means the closed state, and the list is
        # not read — there is no one to attach it to.
        return PatientBanner.closed unless PatientBanner.identifiable?(patient)

        PatientBanner.for_patient(patient, allergies: allergy_status(patient), show_clear: true, open_dfn: @dfn)
      end

      private

      # Missing Patient scope, a failed lookup, and an egress refusal are
      # the same outcome. nil is not a signal to show allergies alone.
      def resolve_patient
        return nil unless @can_read.call("Patient")

        found = find_patient
        return nil if found.nil?

        filtered_patient(found)
      end

      def find_patient
        Patient.find_by_dfn(@dfn)
      rescue StandardError => e
        Rails.logger.warn("[patient-banner] patient load failed: #{e.class}")
        nil
      end

      # The banner shows identity, not race or ethnicity, so it does not
      # read them. A filter that withholds the Patient, or raises, did not
      # produce an identity. Callers treat nil as the closed banner and do
      # not go on to read allergies.
      def filtered_patient(patient)
        filtered = @filter.call(patient.to_fhir(race_ethnicity: false))
        return nil unless filtered.is_a?(Hash)

        Patient.from_fhir(deep_stringify(filtered))
      rescue StandardError => e
        Rails.logger.warn("[patient-banner] patient egress failed: #{e.class}")
        nil
      end

      def allergy_status(patient)
        return AllergyListStatus.not_loaded unless @can_read.call("AllergyIntolerance")

        dfn = canonical_allergy_dfn(patient)
        return AllergyListStatus.not_loaded unless dfn

        source = fetch_allergies(dfn)
        source.to_list_status(filtered_allergy_names(source))
      end

      # The banner shows the patient find_by_dfn resolved. Allergies are read
      # for that record's own dfn — already canonical — or for
      # Patient.canonical_dfn of the session value. "01" and "1" are one
      # patient; a read under the raw session spelling misses the list the
      # chart loads with @patient.dfn. No canonical dfn means not loaded.
      def canonical_allergy_dfn(patient)
        Patient.canonical_dfn(patient.dfn) || Patient.canonical_dfn(@dfn)
      end

      def fetch_allergies(dfn)
        AllergySource.fetch(log_label: "[patient-banner]") do
          SupplementalClinicalResources.merged_allergy_intolerances_for_patient(dfn)
        end
      end

      def filtered_allergy_names(source)
        return nil unless source.ok?

        AllergyListStatus.names_in(@filter.call(AllergySource.bundle(source.records)))
      rescue StandardError => e
        Rails.logger.warn("[patient-banner] allergy egress failed: #{e.class}")
        nil
      end

      # Patient.from_fhir only stringifies the top-level hash. Nested name
      # and identifier keys stay symbols unless this walks them, and a symbol
      # key reads back as a blank name.
      def deep_stringify(value)
        case value
        when Hash
          value.each_with_object({}) { |(key, inner), copy| copy[key.to_s] = deep_stringify(inner) }
        when Array
          value.map { |inner| deep_stringify(inner) }
        else
          value
        end
      end
    end
  end
end
