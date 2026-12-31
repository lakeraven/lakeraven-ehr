# frozen_string_literal: true

module Lakeraven
  module EHR
    class IntakeFormsController < WebController
      rate_limit only: %i[index new create show publish retire]
      before_action :require_authentication
      before_action -> { require_capability!("intake_form.manage") }
      before_action :require_signed_on_site
      before_action :load_form, only: %i[show publish retire]

      def index = @forms = site_forms.order(:name, :version)
      def show; end
      def publish = transition(:publish!, "published")
      def retire = transition(:retire!, "retired")

      def new
        assign_new_fields
        prefill_from_existing if params[:from].present?
      end

      def create
        assign_new_fields
        questionnaire, error = parsed_questionnaire
        return refuse_create(error) if error

        @form = IntakeForm.draft!(site_ien: @site_ien, name: @name, questionnaire: questionnaire)
        redirect_to intake_form_path(@form)
      rescue ActiveRecord::RecordInvalid => e
        @form = e.record
        render :new, status: :unprocessable_content
      rescue IntakeForm::Refused => e
        refuse_create(e.message)
      end

      private

      def require_signed_on_site
        @site_ien = SignedOnSiteGateway.current
        render :no_signed_on_site, status: :service_unavailable unless @site_ien.is_a?(Integer) && @site_ien.positive?
      end

      def site_forms = IntakeForm.where(site_ien: @site_ien)
      def load_form = @form = site_forms.find_by!(id: params[:id])

      def assign_new_fields
        raw = params[:intake_form]
        hash = raw.is_a?(ActionController::Parameters) || raw.is_a?(Hash) ? raw : {}
        @name = hash[:name].to_s.squish
        @questionnaire_text = hash[:questionnaire].is_a?(String) ? hash[:questionnaire] : "{}"
        @form ||= IntakeForm.new
      end

      def prefill_from_existing
        return head(:not_found) unless params[:from].to_s.match?(/\A\d+\z/)

        source = site_forms.find_by(id: params[:from]) or return head(:not_found)
        @name = source.name
        @questionnaire_text = JSON.pretty_generate(source.questionnaire)
      end

      def parsed_questionnaire
        raw = params[:intake_form]
        return [ nil, "Intake form is required" ] unless raw.is_a?(ActionController::Parameters) || raw.is_a?(Hash)

        text = raw[:questionnaire]
        return [ nil, "Questionnaire must be JSON text" ] unless text.is_a?(String)
        return [ nil, "Questionnaire is too large" ] if text.bytesize > 200.kilobytes

        parsed = JSON.parse(text)
        parsed.is_a?(Hash) ? [ parsed, nil ] : [ nil, "Questionnaire must be a JSON object" ]
      rescue JSON::ParserError
        [ nil, "Questionnaire is not valid JSON" ]
      end

      def refuse_create(message)
        (@form = IntakeForm.new(name: @name)).errors.add(:base, message)
        render :new, status: :unprocessable_content
      end

      def transition(method, word)
        @form.public_send(method, by: session[:duz])
        redirect_to intake_form_path(@form), notice: "Intake form #{word}."
      rescue IntakeForm::Refused => e
        flash.now[:alert] = e.message
        render :show, status: :unprocessable_content
      end

      def audit_action = %w[publish retire].include?(action_name) ? "U" : super
      def direct_audit_identifier = action_name == "create" && @form&.persisted? ? @form.id : super

      def audit_outcome_desc
        return super unless %w[create publish retire].include?(action_name)
        retired = @form.retired_form_id if action_name == "publish" && @form&.status == "active"
        [ "intake form #{action_name}", ("retired form #{retired}" if retired), super ].compact.join("; ").presence
      end
    end
  end
end
