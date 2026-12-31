# frozen_string_literal: true

# Synthetic site-manager intake form authoring (#1406).
module IntakeFormSteps
  MOUNT = "/lakeraven-ehr"
  BASE = "#{MOUNT}/intake_forms"
  SITE_IEN = 101
  MANAGER_DUZ = "301"
  NAME = "Nutrition intake"

  def signed_on_site(ien = SITE_IEN)
    Lakeraven::EHR::SignedOnSiteGateway.reader = -> { ien }
  end

  def sample_questionnaire
    { "resourceType" => "Questionnaire",
      "item" => [ { "linkId" => "diet", "text" => "SYNTHETIC diet question", "type" => "string" } ] }
  end

  def questionnaire_with_weight
    sample_questionnaire.merge(
      "item" => sample_questionnaire["item"] + [
        { "linkId" => "weight", "text" => "SYNTHETIC weight", "type" => "integer" }
      ]
    )
  end

  def intake_form_named(name, version)
    Lakeraven::EHR::IntakeForm.find_by!(site_ien: SITE_IEN, name: name, version: version)
  end

  def link_ids_for(form)
    Array(form.questionnaire["item"]).map { |item| item["linkId"] }
  end
end

World(IntakeFormSteps)

Before("@intake_form_authoring") do
  if defined?(Lakeraven::EHR::IntakeForm) && Lakeraven::EHR::IntakeForm.table_exists?
    Lakeraven::EHR::IntakeForm.delete_all
  end
end

After("@intake_form_authoring") do
  if defined?(Lakeraven::EHR::IntakeForm) && Lakeraven::EHR::IntakeForm.table_exists?
    Lakeraven::EHR::IntakeForm.delete_all
  end
  if defined?(Lakeraven::EHR::SignedOnSiteGateway)
    Lakeraven::EHR::SignedOnSiteGateway.reader = nil
  end
end

Given("the signed-on site is EXAMPLE CLINIC") do
  signed_on_site(IntakeFormSteps::SITE_IEN)
end

Given("a site manager is signed in") do
  post "#{IntakeFormSteps::MOUNT}/test_session",
       { duz: IntakeFormSteps::MANAGER_DUZ, user_type: "user", security_keys: "site_manager" }
  assert_includes 200..399, last_response.status, "site manager sign-on failed"
  assert_equal [ "site_manager" ], last_request.env["rack.session"]["security_keys"]
end

Given("a front-desk user is signed in") do
  post "#{IntakeFormSteps::MOUNT}/test_session",
       { duz: "207", user_type: "user", user_name: "PROFILE,REG", security_keys: "registration_menu" }
  assert_includes 200..399, last_response.status, "front-desk sign-on failed"
  assert_equal [ "registration_menu" ], last_request.env["rack.session"]["security_keys"]
end

Given("an active intake form {string} version {int} exists for this site") do |name, version|
  row = nil
  version.times do
    row = Lakeraven::EHR::IntakeForm.draft!(site_ien: IntakeFormSteps::SITE_IEN, name: name, questionnaire: sample_questionnaire)
    row.publish!(by: IntakeFormSteps::MANAGER_DUZ)
  end
  @active_intake_form = row
end

Given("a published intake form {string} version {int} exists for this site") do |name, version|
  step %(an active intake form "#{name}" version #{version} exists for this site)
end

Given("a draft intake form {string} exists for this site") do |name|
  @draft_intake_form = Lakeraven::EHR::IntakeForm.draft!(site_ien: IntakeFormSteps::SITE_IEN, name: name, questionnaire: sample_questionnaire)
end

Given("a draft intake form {string} exists with an attachment item {string}") do |name, link_id|
  questionnaire = {
    "resourceType" => "Questionnaire",
    "item" => [ { "linkId" => link_id, "text" => "SYNTHETIC attachment", "type" => "attachment" } ]
  }
  @draft_intake_form = Lakeraven::EHR::IntakeForm.draft!(site_ien: IntakeFormSteps::SITE_IEN, name: name, questionnaire: questionnaire)
end

When("the site manager authors a new draft version from that form") do
  get "#{IntakeFormSteps::BASE}/new?from=#{@active_intake_form.id}"
  assert_equal 200, last_response.status
  post IntakeFormSteps::BASE,
       { intake_form: { name: @active_intake_form.name, questionnaire: questionnaire_with_weight.to_json } }
  assert_includes 300..399, last_response.status
  @draft_intake_form = Lakeraven::EHR::IntakeForm.order(:version).last
end

When("the site manager publishes the new draft") do
  post "#{IntakeFormSteps::BASE}/#{@draft_intake_form.id}/publish"
  assert_includes 300..399, last_response.status
end

When("the site manager attempts to change the published questionnaire") do
  @published_intake_form = intake_form_named(IntakeFormSteps::NAME, 1)
  @publish_refused = false
  begin
    @published_intake_form.questionnaire = sample_questionnaire.merge("title" => "HACKED")
    @published_intake_form.save!
  rescue ActiveRecord::ReadOnlyRecord, Lakeraven::EHR::IntakeForm::Refused
    @publish_refused = true
  end
  patch "#{IntakeFormSteps::BASE}/#{@published_intake_form.id}",
        { intake_form: { questionnaire: sample_questionnaire.to_json } }
  @http_refused = last_response.status
end

When("the front-desk user attempts to publish the draft") do
  post "#{IntakeFormSteps::BASE}/#{@draft_intake_form.id}/publish"
  @publish_http_status = last_response.status
end

When("the site manager attempts to publish that draft") do
  post "#{IntakeFormSteps::BASE}/#{@draft_intake_form.id}/publish"
  @publish_http_status = last_response.status
  @publish_body = last_response.body
end

Then("intake form {string} version {int} is active") do |name, version|
  form = intake_form_named(name, version)
  assert_equal "active", form.status
end

Then("intake form {string} version {int} is retired and still readable") do |name, version|
  form = intake_form_named(name, version)
  assert_equal "retired", form.status
  assert form.questionnaire["item"].present?
end

Then('intake form {string} version {int} includes question {string}') do |name, version, link_id|
  form = intake_form_named(name, version)
  assert_includes link_ids_for(form), link_id
end

Then('intake form {string} version {int} does not include question {string}') do |name, version, link_id|
  form = intake_form_named(name, version)
  refute_includes link_ids_for(form), link_id
end

Then("the change is refused and version {int} is unchanged") do |version|
  assert @publish_refused || @http_refused == 404 || @http_refused == 422,
         "expected edit refusal, got HTTP #{@http_refused} publish_refused=#{@publish_refused}"
  form = intake_form_named(IntakeFormSteps::NAME, version)
  assert_equal sample_questionnaire, form.questionnaire
end

Then("the publish is refused with forbidden") do
  assert_equal 403, @publish_http_status
end

Then("the draft remains unpublished") do
  assert_equal "draft", @draft_intake_form.reload.status
  assert_nil @draft_intake_form.published_at
end

Then('the publish is refused naming linkId {string}') do |link_id|
  assert_equal 422, @publish_http_status
  assert_includes @publish_body, link_id
end

Then("nothing is published") do
  assert_equal "draft", @draft_intake_form.reload.status
  refute Lakeraven::EHR::IntakeForm.exists?(site_ien: IntakeFormSteps::SITE_IEN, name: @draft_intake_form.name, status: "active")
end
