# frozen_string_literal: true

module Lakeraven
  module EHR
    # Search and read for a type RPMS holds per patient (#845). The controller
    # says how to read one patient's resources (#patient_resources); both the
    # search and the read serve exactly those, under one id
    # (FHIR::PatientScopedId), so a record a search returned can be fetched by
    # that id and validated against what the search served.
    #
    # A read binds the patient compartment from the id, as a search does from
    # its `patient` parameter, before anything reaches RPMS. It audits as that
    # patient's record: the accounting of disclosures counts rows against the
    # Patient, so a read recorded against Condition/<id> would be missing from
    # it. An id that names no patient is a 404 for every caller.
    #
    # A type that declares `_id` (FHIR::SearchCapabilities) can be searched by
    # it alone, and the id's patient is the compartment, as for a read.
    module PatientScopedRead
      extend ActiveSupport::Concern
      include PatientScopedShow

      included do
        rate_limit only: %i[index]

        compartment_bound :index, param: :patient, require_param: true
      end

      def index
        dfn = patient_compartment_dfn
        resources = dfn.present? ? scoped_resources(dfn) : []
        resources = resources.select { |resource| resource[:id] == params[:_id] } if id_search?
        render_bundle_egress(resources)
      end

      private

      # With an `_id` the id names the patient; a `patient` beside it has to
      # name the same one.
      def enforce_declared_compartment!(param, require_param: false)
        return super unless id_search? && params[param].blank?

        authorize_patient_search!(read_patient_dfn)
      end

      def patient_compartment_dfn
        return super if params[:patient].present? || !id_search?

        read_patient_dfn
      end
    end
  end
end
