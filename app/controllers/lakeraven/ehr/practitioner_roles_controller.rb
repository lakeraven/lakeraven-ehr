# frozen_string_literal: true

module Lakeraven
  module EHR
    # PractitionerRole (#1031): one role per division a practitioner may sign
    # on to, from RpmsRpc::Practitioner.roles. Read is by "<duz>-<division ien>".
    class PractitionerRolesController < ApplicationController
      disclosure_surface :fhir_api
      rate_limit only: %i[index show]

      SEARCH_PARAMETERS = %w[practitioner _count _offset _format _elements].freeze
      NUMBER = PractitionerDivisionRole::POSITIVE_WHOLE_NUMBER
      ID_FORMAT = /\A(#{NUMBER})-(#{NUMBER})\z/
      PRACTITIONER_FORMAT = %r{\A(?:Practitioner/)?(#{NUMBER})\z}

      # `practitioner` is required: RPMS has no list of every role.
      def index
        unsupported = request.query_parameters.keys - SEARCH_PARAMETERS
        if unsupported.any?
          return refuse_unsupported(unsupported.first, request.query_parameters[unsupported.first].to_s, SEARCH_PARAMETERS)
        end

        # Bracket forms (`practitioner[]`, `practitioner[a]`) are a practitioner
        # given in a shape this search does not take: malformed, not missing.
        bracketed = raw_query.keys.any? { |key| key.start_with?("practitioner[") }
        given = Array(raw_query["practitioner"])
        return refuse_search_parameter("practitioner", "given once as Practitioner/<n> or <n>") if bracketed
        return render_missing_practitioner if given.all?(&:blank?)
        return refuse_search_parameter("practitioner", "given once") if given.length > 1

        match = PRACTITIONER_FORMAT.match(given.first.to_s)
        return refuse_search_parameter("practitioner", "Practitioner/<n> or <n>, n a positive whole number") unless match

        render_bundle(PractitionerGateway.roles(match[1]).map(&:to_fhir))
      end

      def show
        match = ID_FORMAT.match(params[:id].to_s)
        role = match && PractitionerGateway.roles(match[1]).find { |candidate| candidate.id == params[:id] }
        return render_not_found("PractitionerRole", params[:id]) unless role

        render_fhir(role.to_fhir)
      end

      private

      def render_missing_practitioner
        render_operation_outcome(status: :bad_request, severity: "error", code: "required",
          diagnostics: "Search parameter 'practitioner' is required")
      end
    end
  end
end
