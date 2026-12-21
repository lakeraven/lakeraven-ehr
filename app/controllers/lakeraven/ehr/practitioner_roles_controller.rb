# frozen_string_literal: true

module Lakeraven
  module EHR
    # PractitionerRole (#1031): one role per division a practitioner may sign
    # on to, from RpmsRpc::Practitioner.roles. Read is by "<duz>-<division ien>".
    class PractitionerRolesController < ApplicationController
      disclosure_surface :fhir_api
      rate_limit only: %i[index show]

      SEARCH_PARAMETERS = %w[practitioner _count _offset _format].freeze
      ID_FORMAT = /\A([1-9]\d*)-([1-9]\d*)\z/
      PRACTITIONER_FORMAT = %r{\A(?:Practitioner/)?([1-9]\d*)\z}

      # `practitioner` is required: RPMS has no list of every role.
      def index
        unsupported = request.query_parameters.keys - SEARCH_PARAMETERS
        if unsupported.any?
          return refuse_unsupported(unsupported.first, request.query_parameters[unsupported.first].to_s, SEARCH_PARAMETERS)
        end

        match = PRACTITIONER_FORMAT.match(params[:practitioner].to_s)
        return refuse_search_parameter("practitioner", "Practitioner/<n> or <n>, n a positive whole number") unless match

        render_bundle(PractitionerGateway.roles(match[1]).map(&:to_fhir))
      end

      def show
        match = ID_FORMAT.match(params[:id].to_s)
        role = match && PractitionerGateway.roles(match[1]).find { |candidate| candidate.id == params[:id] }
        return render_not_found("PractitionerRole", params[:id]) unless role

        render_fhir(role.to_fhir)
      end
    end
  end
end
