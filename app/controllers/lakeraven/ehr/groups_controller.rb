# frozen_string_literal: true

module Lakeraven
  module EHR
    # FHIR Group read for a bulk-export cohort (#216).
    #
    # Authorization is decided before the cohort is read. A token without
    # Patient read is the same 403 for every id, and so is a patient-bound
    # token: this read lists patients, and a bound token has no cohort it
    # may read. An unknown id, an id that cannot name a record, a cohort
    # with no rows, and a cohort whose member list the egress filter
    # empties or omits are the same not-found. The filter hash is refused
    # when any top-level key is both a String and a Symbol, when the
    # stringified resourceType is not exactly "Group", and when member is
    # not a list. The diagnostics are fixed: the caller's id is never
    # copied into them. Quantity is the length of member on that
    # stringified body.
    class GroupsController < ApplicationController
      disclosure_surface :fhir_api
      rate_limit only: :show

      NOT_FOUND_DIAGNOSTICS = "Group not found"

      def show
        return unless group_read_authorized?

        group_id = params[:id].to_s
        return render_group_not_found unless fhir_group_id?(group_id)

        members = FhirGroupMember.members_of(group_id)
        return render_group_not_found if members.empty?

        render_filtered_group(group_resource(group_id, members))
      end

      private

      # The audit log's FHIR id grammar. Checked before members_of so a
      # probe that cannot name a row never reaches the table.
      def fhir_group_id?(group_id)
        group_id.match?(FHIR_ID_PATTERN)
      end

      def render_group_not_found
        render_operation_outcome(
          status: :not_found,
          severity: "error",
          code: "not-found",
          diagnostics: NOT_FOUND_DIAGNOSTICS
        )
      end

      # Patient read, then the compartment. A bound token names no patient
      # on this read, so it is refused whole. Neither check reads the cohort.
      def group_read_authorized?
        disclosed_patient_read_authorized? && authorize_patient_search!(nil)
      end

      def disclosed_patient_read_authorized?
        return true if can_read?("Patient")

        render_forbidden("Insufficient scope for reading Patient")
        false
      end

      # Fail closed on the filter hash. A top-level key present as both a
      # String and a Symbol is refused before stringify collapses the two.
      # The hash is then stringified once, and resourceType, member, and
      # quantity are read only from that body. Anything other than
      # resourceType "Group" is refused. No member list, or an empty one,
      # is the same not-found as an unknown cohort. A member value that is
      # not a list is refused. Quantity is the length of that list.
      def render_filtered_group(payload)
        filtered = filter_fhir_for_egress(payload)
        return refuse_unfiltered_fhir_egress unless filtered
        return refuse_unfiltered_fhir_egress if string_and_symbol_keys?(filtered)

        body = filtered.deep_stringify_keys
        return refuse_unfiltered_fhir_egress unless body["resourceType"] == "Group"

        members = body["member"]
        return render_group_not_found if members.nil?
        return refuse_unfiltered_fhir_egress unless members.is_a?(Array)
        return render_group_not_found if members.empty?

        render_egress_json(body.merge("quantity" => members.length))
      end

      def render_egress_json(body)
        render json: body, status: :ok, content_type: fhir_egress_content_type
      end

      # String keys, because the egress seam matches resourceType on the
      # hash it is given.
      def group_resource(group_id, members)
        {
          "resourceType" => "Group",
          "id" => group_id,
          "type" => "person",
          "actual" => true,
          "member" => members.map { |row| member_reference(row) }
        }
      end

      # True when one top-level name is stored as both a String and a Symbol.
      # Read from the key list: indifferent lookup would treat them as one.
      def string_and_symbol_keys?(hash)
        keys = hash.keys
        keys.any? { |key| key.is_a?(String) && keys.include?(key.to_sym) }
      end

      def member_reference(row)
        { "entity" => { "reference" => "Patient/#{row.patient_dfn}" } }
      end
    end
  end
end
