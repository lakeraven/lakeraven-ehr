# frozen_string_literal: true

require "nokogiri"
require_relative "../dummy/lib/lakeraven_demo_seeds"

# Shared helpers for persistent patient banner specification tests (#466).
module PatientBannerTestHelper
  MOUNT = "/lakeraven-ehr"
  DUZ = "99999"
  SCREENING_SCOPES = Lakeraven::EHR::SessionScopePolicy.scope_string(security_keys: [ :behavioral_health_user ])
  CHART_SCOPES = "system/*.read"
  BANNER_SCOPES = [
    "user/Patient.read",
    "user/AllergyIntolerance.read",
    "user/Condition.read",
    "user/MedicationRequest.read",
    "user/Observation.read",
    "user/QuestionnaireResponse.read",
    "user/QuestionnaireResponse.write"
  ].join(" ")

  def enable_forgery_protection!
    @forgery_was = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  def restore_forgery_protection!
    return if @forgery_was.nil?

    ActionController::Base.allow_forgery_protection = @forgery_was
    @forgery_was = nil
  end

  def with_demo_clinical_seeds
    @demo_original_client = RpmsRpc.configuration.client
    RpmsStandIn.install! { |rpms| LakeravenDemoSeeds.seed(rpms) }
    yield
  ensure
    RpmsRpc.configure { |c| c.client = @demo_original_client } if @demo_original_client
    @demo_original_client = nil
  end

  def clinician_token(scopes:, app_name: Lakeraven::EHR::SmartAuthentication::BROWSER_SSO_APP_NAME, duz: DUZ)
    app = Doorkeeper::Application.create!(
      name: app_name, redirect_uri: "https://example.test/callback",
      scopes: scopes, confidential: true
    )
    token = Doorkeeper::AccessToken.create!(
      application: app, scopes: scopes, resource_owner_id: duz, expires_in: 3600
    )
    if app_name == Lakeraven::EHR::SmartAuthentication::BROWSER_SSO_APP_NAME && token.has_attribute?(:browser_session)
      token.update_column(:browser_session, true)
    end
    token
  end

  # keys: the security keys RPMS reported at sign-on, by their Roles names.
  def sign_in_clinician!(scopes: BANNER_SCOPES, duz: DUZ, keys: [])
    @clinician_token = clinician_token(scopes: scopes, duz: duz)
    banner_request(
      :post, "#{MOUNT}/test_session",
      {
        duz: duz, user_type: "provider", security_keys: Array(keys).join(","),
        smart_token: @clinician_token.plaintext_token || @clinician_token.token
      }
    )
    @csrf_token = nil
  end

  def current_response
    if respond_to?(:response) && !response.nil?
      response
    else
      last_response
    end
  end

  def html_response_body
    current_response.body
  end

  def follow_redirect_if_needed!
    follow_redirect! if current_response.redirect?
  end

  def csrf_token
    @csrf_token ||= begin
      get "#{MOUNT}/login"
      html_response_body[/name="csrf-token" content="([^"]+)"/, 1]
    end
  end

  def open_patient_context!(dfn)
    banner_request(:post, "#{MOUNT}/patients/#{dfn}/context", { authenticity_token: csrf_token })
    follow_redirect_if_needed!
  end

  def bearer_headers(token = nil)
    token ||= @chart_token
    { "Authorization" => "Bearer #{token.plaintext_token || token.token}" }
  end

  def setup_chart_bearer!(scopes: CHART_SCOPES)
    @chart_token = clinician_token(
      scopes: scopes,
      app_name: "chart-spec",
      duz: nil
    )
    @chart_headers = bearer_headers(@chart_token)
  end

  def teardown_oauth!
    Doorkeeper::AccessToken.delete_all
    Doorkeeper::Application.delete_all
  end

  def patient_banner_node
    Nokogiri::HTML(html_response_body).at_css("#patient-banner")
  end

  def allergies_field_node
    patient_banner_node&.at_css("[data-allergies-state]")
  end

  def assert_patient_banner!
    node = patient_banner_node
    assert node, "Expected #patient-banner on the page"
    node
  end

  def assert_banner_sticky_stylesheet!
    banner = patient_banner_node
    inline_sticky = banner["style"].to_s.match?(/position:\s*sticky/i)
    class_sticky = banner["class"].to_s.split.include?("sticky")

    assert inline_sticky || class_sticky,
           "Expected #patient-banner to be sticky via the Tailwind class or an inline style"
  end

  def assert_banner_demographics!(name:, mrn:, dob:, age:, sex:)
    banner = assert_patient_banner!
    text = banner.text
    assert_includes text, name, "banner name"
    assert_includes text, mrn.to_s, "banner MRN/HRN"
    assert_includes text, dob, "banner DOB"
    assert_includes text, age.to_s, "banner age"
    assert_includes text, sex, "banner sex"
  end

  def assert_allergies_state!(state, text_fragment: nil)
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    assert_equal state, field["data-allergies-state"]
    assert_includes field.text, text_fragment if text_fragment
  end

  def assert_empty_banner!
    banner = assert_patient_banner!
    # No patient open: the bar is the patient search (rpms-ux S-CHT-01.7), posted.
    form = banner.at_css("form#patient-search")
    assert form, "Expected the patient search in the empty banner"
    assert_equal "post", form["method"]
    assert form.at_css("input[name='q']"), "Expected a search field in the empty banner"
  end

  def submit_clear_patient_context!
    banner = assert_patient_banner!
    form = banner.at_css("form") ||
           Nokogiri::HTML(html_response_body).css("#patient-banner form").first
    assert form, "Expected a form for Clear patient context inside #patient-banner"

    action = form["action"].to_s
    action = "#{MOUNT}#{action}" if action.start_with?("/")

    params = {}
    form.css("input").each do |input|
      next if input["name"].blank?

      params[input["name"]] = input["value"]
    end
    params["authenticity_token"] = csrf_token if params["authenticity_token"].blank?

    method = form.at_css('input[name="_method"]')&.[]("value") || form["method"] || "post"
    case method.to_s.downcase
    when "delete"
      banner_request(:delete, action, params)
    when "patch"
      banner_request(:patch, action, params)
    else
      banner_request(:post, action, params)
    end
    follow_redirect_if_needed!
  end

  def banner_request(verb, path, params)
    if respond_to?(:integration_session)
      send(verb, path, params: params)
    else
      send(verb, path, params)
    end
  end
  private :banner_request

  # What RpmsRpc::Allergy.assessment answers for the patient. Its states:
  # allergies on file (assessed, rows), no known allergies (assessed, nka),
  # not assessed (neither), and a conflicting reply (conflict: a marker beside
  # rows, so the rows are known but are not a complete list).
  def answer_allergy_assessment!(dfn, assessed:, nka: false, allergens: [], conflict: false)
    rows = allergens.each_with_index.map do |allergen, i|
      { ien: (i + 1).to_s, allergen: allergen, severity: nil, signs: nil, altered: false }
    end
    assessment = { assessed: assessed, nka: nka, allergies: rows }
    assessment[:conflict] = true if conflict
    RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, dfn, with: assessment)
  end

  def seed_nka_allergy_assessment!(dfn)
    answer_allergy_assessment!(dfn, assessed: true, nka: true)
  end

  # #1304: the pinned rpms-rpc answers the same unassessed shape for a real
  # "^No Allergy Assessment" marker, an empty reply, a mangled marker and
  # "^No allergies found.", so the engine cannot prove "never assessed" yet.
  # Until it can, an unassessed or indeterminate answer is a read that could
  # not be loaded: never "No allergy assessment recorded", never "No known
  # allergies".
  def assert_allergies_unassessed_or_indeterminate!
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    assert_equal "not-loaded", field["data-allergies-state"]
    refute_includes field.text, "None recorded"
    refute_includes field.text, "No Known Allergies"
    assert_allergies_could_not_be_loaded!
  end

  ALLERGY_WARNING_CLASS = "patient-banner__allergies--warning"
  ALLERGY_NONE_CLASS = "patient-banner__allergies--none"

  # The allergy field's text without the chart's recording actions: a user
  # holding allergy.record sees a "Record no known allergies" button there,
  # which is an action, not what the banner says about the list.
  def allergies_field_status_text
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    copy = field.dup
    copy.css(".patient-banner__allergy-actions").each(&:remove)
    copy.text
  end

  def allergies_field_classes
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    field["class"].to_s.split
  end

  # #1304 read failed: "Allergies could not be loaded", in the warning style.
  # Never a reassurance, never "no assessment".
  def assert_allergies_could_not_be_loaded!
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    assert_equal "not-loaded", field["data-allergies-state"]
    assert_includes field.text, "Allergies could not be loaded"
    refute_includes field.text, "Not loaded"
    refute_match(/no known allergies/i, allergies_field_status_text)
    refute_includes field.text, "No allergy assessment recorded"
    refute_includes field.text, "None recorded"
    assert_includes allergies_field_classes, ALLERGY_WARNING_CLASS,
                    "a list that could not be loaded is shown in the warning style"
    refute_includes allergies_field_classes, ALLERGY_NONE_CLASS
  end

  # #1304 withheld: RPMS refused the read, or this session may not read
  # AllergyIntolerance. Nothing else is withheld: entries missing after the
  # egress filter could not be loaded. Says so, without saying why, and never
  # as empty.
  def assert_allergies_withheld!
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    assert_equal "withheld", field["data-allergies-state"]
    assert_includes field.text, "Allergy list withheld"
    refute_match(/no known allergies/i, allergies_field_status_text)
    refute_includes field.text, "No allergy assessment recorded"
    refute_includes field.text, "None recorded"
    refute_includes field.text, "Not loaded"
    refute_match(/sensitive|restricted|part 2|permission/i, field.text,
                 "the withheld text must not say why, so it does not reveal a sensitive record")
    assert_includes allergies_field_classes, ALLERGY_WARNING_CLASS
    refute_includes allergies_field_classes, ALLERGY_NONE_CLASS
  end

  # #1304 NKA stays explicit: "No known allergies", in the green style.
  def assert_allergies_no_known_allergies!
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    assert_equal "none-recorded", field["data-allergies-state"]
    assert_includes allergies_field_status_text, "No known allergies"
    refute_includes field.text, "None recorded"
    refute_includes field.text, "No allergy assessment recorded"
    assert_includes allergies_field_classes, ALLERGY_NONE_CLASS
    refute_includes allergies_field_classes, ALLERGY_WARNING_CLASS
  end

  def scopes_without_patient_read
    [
      "user/AllergyIntolerance.read",
      "user/QuestionnaireResponse.read",
      "user/QuestionnaireResponse.write"
    ].join(" ")
  end

  def owned_and_foreign_wire_allergy_rows
    [
      { ien: 1, allergen: "Penicillin", reaction: "Hives", severity: "moderate",
        clinical_status: "active" },
      { ien: "foreign-1", patient_dfn: "2", allergen: "Sulfa Drugs", reaction: "Rash",
        severity: "moderate", clinical_status: "active" }
    ]
  end

  def assert_allergies_incomplete_with_known_names!(*names)
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    assert_equal "not-loaded", field["data-allergies-state"]
    refute_includes field.text, "None recorded"
    assert_match(/incomplete/i, field.text)
    names.flatten.each do |name|
      assert_includes field.text, name, "expected allergy #{name} in banner allergies field"
    end
  end

  def assert_dashboard_and_chart_allergies_incomplete_with_known_names!(*names)
    get "#{MOUNT}/dashboard"
    assert_response :ok
    assert_allergies_incomplete_with_known_names!(*names)

    setup_chart_bearer!
    get "#{MOUNT}/patients/1", headers: @chart_headers
    assert_response :ok
    assert_allergies_incomplete_with_known_names!(*names)
    assert_chart_allergy_strip_incomplete_with_known_names!(*names)
  end

  def assert_chart_allergy_strip_incomplete_with_known_names!(*names)
    doc = Nokogiri::HTML(html_response_body)
    # The chart shows its allergies once: the banner's alert, with the chart's detail.
    strip = doc.at_css("#patient-banner [data-allergies-state]")
    assert strip, "Expected the chart's allergy alert in the banner"
    assert_equal 1, doc.css("[data-allergies-state]").size, "the chart shows its allergies once"
    strip_text = strip.text
    assert_match(/incomplete/i, strip_text)
    names.flatten.each do |name|
      assert_includes strip_text, name, "expected allergy #{name} in chart allergy strip"
    end
    refute_includes strip_text, "None recorded"
  end

  def assert_banner_patient_details_unavailable!
    banner = assert_patient_banner!
    assert_match(/could not be shown/i, banner.text)
    refute_includes banner.text, "Alice Anderson"
    refute_includes banner.text, "May 15, 1980"
    refute_includes banner.text, "Penicillin"
    refute_includes banner.text, "Shellfish"
    refute_match(/MRN\s*\/\s*DFN/i, banner.text)
    assert_nil banner.at_css("form#patient-search"), "patient mode shows the patient, not the search"
    clear = banner.css("button, input[type=submit]").find { |n| n.text.match?(/clear patient context/i) }
    assert clear, "Expected Clear patient context control in banner"
  end

  def assert_chart_patient_banner_sticky!
    body = html_response_body
    banner = patient_banner_node
    # The chart renders in the engine layout, so the banner is sticky the
    # same way as on every other page: the Tailwind class.
    assert body.include?("tailwind"), "Expected the chart to link the engine's Tailwind build"
    assert banner["class"].to_s.split.include?("sticky"),
           "Expected #patient-banner to carry the sticky class on the chart"
  end

  def assert_dashboard_and_chart_allergies_not_loaded!
    get "#{MOUNT}/dashboard"
    assert_response :ok
    assert_allergies_unassessed_or_indeterminate!

    setup_chart_bearer!
    get "#{MOUNT}/patients/1", headers: @chart_headers
    assert_response :ok
    assert_allergies_unassessed_or_indeterminate!
  end

  def allergies_label_text
    field = allergies_field_node
    assert field, "Expected allergies field inside #patient-banner"
    field.text.gsub(/\s*Allergies\s*/i, "").strip
  end

  def assert_audit_includes_patient!(dfn)
    assert Lakeraven::EHR::AuditEvent.exists?(entity_type: "Patient", entity_identifier: dfn.to_s),
           "Expected an AuditEvent row for Patient/#{dfn}"
  end

  def refute_audit_entity_identifier!(identifier)
    refute Lakeraven::EHR::AuditEvent.exists?(entity_identifier: identifier.to_s),
           "Unexpected AuditEvent with entity_identifier #{identifier.inspect}"
  end

  def refute_audit_patient!(dfn)
    refute Lakeraven::EHR::AuditEvent.exists?(entity_type: "Patient", entity_identifier: dfn.to_s),
           "Unexpected AuditEvent for Patient/#{dfn}"
  end

  def with_wire_allergies_for_patient(rows)
    original = Lakeraven::EHR::AllergyIntolerance.gateway
    gateway = Class.new do
      define_singleton_method(:for_patient) { |_dfn| rows }
    end
    Lakeraven::EHR::AllergyIntolerance.gateway = gateway
    yield
  ensure
    Lakeraven::EHR::AllergyIntolerance.gateway = original
  end

  def with_merged_allergies_for_patient(records)
    klass = Lakeraven::EHR::SupplementalClinicalResources
    original = klass.method(:merged_allergy_intolerances_for_patient)
    klass.define_singleton_method(:merged_allergy_intolerances_for_patient) do |_dfn|
      records
    end
    yield
  ensure
    klass.define_singleton_method(:merged_allergy_intolerances_for_patient, original)
  end

  # error: what the allergy read raises; a StandardError by default.
  def with_allergy_source_raising(error = StandardError.new("allergy source unavailable"))
    klass = Lakeraven::EHR::SupplementalClinicalResources
    original = klass.method(:merged_allergy_intolerances_for_patient)
    klass.define_singleton_method(:merged_allergy_intolerances_for_patient) do |_dfn|
      raise error
    end
    yield
  ensure
    klass.define_singleton_method(:merged_allergy_intolerances_for_patient, original)
  end

  def with_egress_bundle_after_filter(transform)
    filter = Lakeraven::EHR::Part2EgressFilter.singleton_class
    original = filter.instance_method(:call)
    filter.define_method(:call) do |payload|
      result = original.bind(Lakeraven::EHR::Part2EgressFilter).call(payload)
      transform.call(result)
    end
    yield
  ensure
    filter.define_method(:call, original)
  end

  def strip_allergy_intolerances_from_bundle(payload)
    return payload unless payload.is_a?(Hash)

    bundle = payload.deep_dup.deep_stringify_keys
    bundle["entry"]&.reject! { |e| e.dig("resource", "resourceType") == "AllergyIntolerance" }
    bundle
  end
end
