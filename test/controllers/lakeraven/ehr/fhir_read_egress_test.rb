# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class FhirReadEgressTest < ActionDispatch::IntegrationTest
      include SmartAuthTestHelper

      setup do
        setup_smart_auth(scopes: "system/*.read system/*.write")

        post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1" }, headers: @headers
        export_body = JSON.parse(response.body)
        @export_id = export_body["id"]

        get "/lakeraven-ehr/exports/#{@export_id}", headers: @headers
        manifest = JSON.parse(response.body)
        @manifest_output = manifest["output"]

        patient_file = manifest["output"]&.find { |f| f["type"] == "Patient" }
        @export_file_url = patient_file&.dig("url")
        @export_file_path = @export_file_url ? URI.parse(@export_file_url).path : "/lakeraven-ehr/exports/#{@export_id}/files/patient.ndjson"

        @audit_csv_file = manifest["output"]&.find { |f| f["type"] == "audit_csv" }
        @audit_csv_file_url = @audit_csv_file&.dig("url")
        @audit_csv_file_path = @audit_csv_file_url ? URI.parse(@audit_csv_file_url).path : "/lakeraven-ehr/exports/#{@export_id}/files/audit_log.csv"

        @audit_event = AuditEvent.create!(
          event_type: "rest", action: "R", outcome: "0",
          entity_type: "Patient", entity_identifier: "1"
        )
      end

      teardown do
        ActionController::Base.allow_forgery_protection = @forgery_was unless @forgery_was.nil?
        teardown_smart_auth
      end

      # Non-disclosing or out-of-scope controller actions that are explicitly allowed to bypass the seam.
      ALLOWED_WITHOUT_SEAM = [
        "lakeraven/ehr/demo_visits#show",     # Dev-gated demo UI, not API egress
        "lakeraven/ehr/demo_visits#vitals",   # Dev-gated demo UI
        "lakeraven/ehr/demo_visits#pov",      # Dev-gated demo UI
        "lakeraven/ehr/demo_visits#note",     # Dev-gated demo UI
        "lakeraven/ehr/demo_visits#close",    # Dev-gated demo UI
        "lakeraven/ehr/demo_visits#reset",    # Dev-gated demo UI
        "lakeraven/ehr/demo_visits#new",      # Dev-gated demo UI
        "lakeraven/ehr/demo_visits#summary",  # Dev-gated demo UI
        "lakeraven/ehr/screenings#create",    # Clinician entry form (#1003): renders the patient's open visits (date, clinic, provider) only from Encounter resources passed through filter_fhir_for_egress; not a FHIR read
        "lakeraven/ehr/screenings#new",       # Clinician entry form (#1003): renders the patient's open visits (date, clinic, provider) only from Encounter resources passed through filter_fhir_for_egress; not a FHIR read
        "lakeraven/ehr/allergies#new",              # Session-authenticated clinician entry/write surface (#644); discloses no stored clinical data
        "lakeraven/ehr/allergies#create",            # Session-authenticated clinician entry/write surface (#644); discloses no stored clinical data
        "lakeraven/ehr/allergies#no_known_allergies", # Session-authenticated clinician entry/write surface (#644); discloses no stored clinical data
        "lakeraven/ehr/progress_notes#new",    # Session-authenticated note entry (#1001): the open visits' date, time and location, no stored note or clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/progress_notes#create", # Session-authenticated note write and sign (#1001); answers with the form or a redirect, not disclosure
        "lakeraven/ehr/chief_complaints#new",    # Session-authenticated chief complaint entry (S-TRI-07.1): the open visits' date, time and location; discloses no stored clinical data
        "lakeraven/ehr/chief_complaints#create", # Session-authenticated chief complaint write (S-TRI-07.1); answers with the form or a redirect, not disclosure
        "lakeraven/ehr/allergy_reviews#new",    # Session-authenticated allergy review (S-TRI-04.1): the open visits' date, time and location; discloses no stored clinical data
        "lakeraven/ehr/allergy_reviews#create", # Session-authenticated allergy review write (S-TRI-04.1); answers with the form or a redirect, not disclosure
        "lakeraven/ehr/problems#new",    # Session-authenticated problem entry (S-VIS-02.2): one concept, refused before any patient read when it maps into F10-F19 or cannot be classified
        "lakeraven/ehr/problems#create", # Session-authenticated problem write (S-VIS-02.2, S-VIS-02.3); the same refusal; answers with the form or a redirect
        "lakeraven/ehr/problems#show",   # The problem just filed, read back; a problem whose codes are in F10-F19 or unclassified is not shown (404)
        "lakeraven/ehr/vitals#new",    # Session-authenticated vitals entry (S-TRI-02): the open visits' date, time and location; discloses no stored clinical data
        "lakeraven/ehr/vitals#create", # Session-authenticated vitals write (S-TRI-02); answers with the form, RPMS's reason for a refused value, or a redirect
        # In-clinic consent (#793). HTML for the chart and the locked tablet,
        # not a FHIR read. The list shows title, version, and status. The
        # kiosk shows the template plus the patient's name and date of birth.
        # Signature bytes stay on the row.
        "lakeraven/ehr/consents#index",
        "lakeraven/ehr/consents#new",
        "lakeraven/ehr/consents#handover",
        "lakeraven/ehr/consents#revocation",
        "lakeraven/ehr/consent_kiosk#show",
        "lakeraven/ehr/consent_kiosk#create",
        "lakeraven/ehr/consent_kiosk#unlock",
        "lakeraven/ehr/sessions#new",         # Web UI login
        "lakeraven/ehr/sessions#create",      # Web UI login
        "lakeraven/ehr/sessions#destroy",     # Web UI logout
        "lakeraven/ehr/sessions#accept_demo_terms", # Public demo terms (#952): sets a cookie, no data
        "lakeraven/ehr/dashboards#show",      # Web UI dashboard; banner patient/allergy via filter_fhir_for_egress
        "lakeraven/ehr/chart_searches#show",   # Patient bar: my recent patients' name, DOB, sex, HRN; no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/chart_searches#create", # Patient bar search: name, DOB, sex, HRN as registration's lookup; revisit with Part 2 (#494)
        "lakeraven/ehr/notifications#index",   # The user's RPMS notifications (S-SGN-02.1): patient name, HRN, the alert's text and its comment or long text (BEHOXQ ALRMSG), which can name a result or an order; revisit with Part 2 (#494)
        "lakeraven/ehr/notifications#destroy",          # Removing one of the user's notifications (S-SGN-02.2): a write, redirects to the list
        "lakeraven/ehr/notification_forwards#new",      # Forwarding one (S-SGN-02.4): the notification's text and patient name, as the list shows them; revisit with Part 2 (#494)
        "lakeraven/ehr/notification_forwards#find",     # The colleague search: users' names, and the notification as on #new
        "lakeraven/ehr/notification_forwards#create",   # Forwarding it (S-SGN-02.4): a write, not disclosure
        "lakeraven/ehr/registration/patients#index", # Front-desk lookup: registration demographics (name, HRN, DOB, status), no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/patients#show",  # Registration demographics (name, HRN, DOB, sex), no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/patients#new",     # Registration entry form (S-REG-02), not disclosure
        "lakeraven/ehr/registration/patients#create",  # Registration entry; possible matches show registration demographics only; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/patients#confirm", # Registration entry after review; as #create
        "lakeraven/ehr/registration/demographics#edit",   # Registration demographics form (S-REG-20), no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/demographics#update", # Registration demographics edit; as #edit
        "lakeraven/ehr/registration/addresses#edit",      # Address and phones form (S-REG-21), no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/addresses#update",    # Address and phones edit; as #edit
        "lakeraven/ehr/registration/contacts#edit",    # The contact form (S-REG-08): registration demographics, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/contacts#update",  # Saving a contact (S-REG-08), not disclosure
        "lakeraven/ehr/registration/languages#edit",   # The languages form (S-REG-10): registration demographics, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/languages#update", # Saving the languages (S-REG-10), not disclosure
        "lakeraven/ehr/registration/other_names#index",   # Other names the patient has used (S-REG-12): registration demographics, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/other_names#create",  # Adding an other name (S-REG-12), not disclosure
        "lakeraven/ehr/registration/other_names#destroy", # Removing an other name (S-REG-12), not disclosure
        "lakeraven/ehr/registration/social_statuses#edit",   # The migrant, homeless and internet questions (S-REG-11): registration data, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/social_statuses#update", # Saving the answers (S-REG-31.3), not disclosure
        "lakeraven/ehr/registration/preferred_names#edit",   # The name the patient goes by (S-REG-12.1): registration demographics, no clinical record
        "lakeraven/ehr/registration/preferred_names#update", # Saving the preferred name (S-REG-12.1), not disclosure
        "lakeraven/ehr/registration/other_tribes#index",   # A patient's other tribes (S-REG-07.2): registration data, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/other_tribes#create",  # Adding an other tribe (S-REG-07.2), not disclosure
        "lakeraven/ehr/registration/other_tribes#destroy", # Removing an other tribe (S-REG-07.2), not disclosure
        "lakeraven/ehr/registration/eligibility_modifiers#index",   # The reasons behind an eligibility status (S-REG-07.3): registration data, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/eligibility_modifiers#create",  # Adding a reason (S-REG-07.3), not disclosure
        "lakeraven/ehr/registration/eligibility_modifiers#destroy", # Removing a reason (S-REG-07.3), not disclosure
        "lakeraven/ehr/registration/advance_directives#index",   # Whether the patient has an advance directive (S-REG-17): the registration answer in #9000040, not the document itself; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/advance_directives#create",  # Recording an answer (S-REG-17), not disclosure
        "lakeraven/ehr/registration/advance_directives#edit",    # The form for changing an answer (S-REG-17.6): the same answer #index shows
        "lakeraven/ehr/registration/advance_directives#update",  # Changing an answer (S-REG-17.6), not disclosure
        "lakeraven/ehr/registration/advance_directives#destroy", # Removing an answer (S-REG-17.5), not disclosure
        "lakeraven/ehr/registration/setup/tables#index",                # The setup tables a user may open (#982): links only, no patient data
        "lakeraven/ehr/registration/setup/eligibility_modifiers#index",  # The site's eligibility modifier table (#982): site setup, no patient data
        "lakeraven/ehr/registration/setup/eligibility_modifiers#new",    # Adding a modifier (#982), not disclosure
        "lakeraven/ehr/registration/setup/eligibility_modifiers#create", # Adding a modifier (#982), not disclosure
        "lakeraven/ehr/registration/setup/eligibility_modifiers#edit",   # Renaming a modifier (#982), not disclosure
        "lakeraven/ehr/registration/setup/eligibility_modifiers#update", # Renaming a modifier (#982), not disclosure
        "lakeraven/ehr/registration/setup/local_flags#index",  # The site's local flag definitions (#983): site setup, no patient or assignment data
        "lakeraven/ehr/registration/setup/local_flags#new",    # Defining a flag (#983), not disclosure
        "lakeraven/ehr/registration/setup/local_flags#create", # Defining a flag (#983), not disclosure
        "lakeraven/ehr/registration/setup/local_flags#edit",   # A flag definition and its edit history (#983): no patient data
        "lakeraven/ehr/registration/setup/local_flags#update", # Changing a flag definition (#983), not disclosure
        "lakeraven/ehr/registration/race_ethnicities#edit",   # Race and ethnicity (S-REG-20.2): registration demographics, no clinical record
        "lakeraven/ehr/registration/race_ethnicities#update", # Saving race and ethnicity (S-REG-20.2), not disclosure
        "lakeraven/ehr/registration/applications#new",    # The form to record an application for coverage (S-REG-03.3): no clinical record
        "lakeraven/ehr/registration/applications#create", # Recording an application (S-REG-03.3), not disclosure
        "lakeraven/ehr/registration/applications#update", # Recording what happened to it (S-REG-03.4, 03.5), not disclosure
        "lakeraven/ehr/registration/eligibilities#edit",   # Tribe and eligibility form (S-REG-07.1), registration data, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/eligibilities#update", # Tribe and eligibility edit; as #edit
        "lakeraven/ehr/registration/coverages#index",  # Payer, member number and dates for billing (S-REG-03), no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/registration/coverages#new",    # Coverage entry form (S-REG-03.1), not disclosure
        "lakeraven/ehr/registration/coverages#create", # Coverage entry (S-REG-03.1); answers with the form or a redirect
        "lakeraven/ehr/scheduling/clinics#index",     # Scheduling: clinic resources, no patient data
        "lakeraven/ehr/scheduling/clinics#show",      # A clinic day: appointment times and patient names, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/clinics#week",      # A clinic week: the same as the day, over seven days; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/open_times#index",  # Open times in a clinic's blocks: times only, no patient data
        "lakeraven/ehr/scheduling/wait_lists#index",   # A clinic's wait list (S-SCH-10): patient names, reasons and recall dates, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/wait_lists#new",     # Adding to the wait list (S-SCH-10), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#create",  # Adding to the wait list (S-SCH-10), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#edit",    # Changing an entry (S-SCH-10.4), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#update",  # Changing an entry (S-SCH-10.4), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#removal", # Taking an entry off (S-SCH-10.5), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#remove",  # Taking an entry off (S-SCH-10.5), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#booking", # Booking from the list (S-SCH-10.7), not disclosure
        "lakeraven/ehr/scheduling/wait_lists#book",    # Booking from the list (S-SCH-10.7), not disclosure
        "lakeraven/ehr/scheduling/patient_appointments#index", # One patient's appointments: clinics, times, statuses, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/needing_action#index", # Appointments needing action (#875): times, clinics and patient names, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/appointment_lists#index", # The appointments across a scheduler's clinics (S-SCH-05.5): times, clinics and patient names, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/appointments#new",   # Booking form: patient name, HRN, date of birth, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/appointments#create", # Booking entry, not disclosure
        "lakeraven/ehr/scheduling/quick_registrations#new",    # Registering a caller from scheduling (S-REG-05): an entry form, not disclosure
        "lakeraven/ehr/scheduling/quick_registrations#create", # Registration entry; possible matches show registration demographics only; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/cancellations#new",    # Cancel form: patient name and time, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/cancellations#create", # Cancellation entry, not disclosure
        "lakeraven/ehr/scheduling/checkins#new",         # Check-in form: patient name and time, provider names, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/checkins#create",      # Check-in entry, not disclosure
        "lakeraven/ehr/scheduling/reschedules#new",      # Move form: patient name, time, open times, reasons, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/reschedules#create",   # Move entry, not disclosure
        "lakeraven/ehr/scheduling/walk_ins#new",         # Walk-in form: no patient until searched
        "lakeraven/ehr/scheduling/walk_ins#find",        # Walk-in searches: patient name, HRN, date of birth, provider names, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/walk_ins#create",      # Walk-in entry, not disclosure
        "lakeraven/ehr/scheduling/appointment_details#new",    # Details form: patient name, time, note or remarks, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/appointment_details#create", # Details entry, not disclosure
        "lakeraven/ehr/scheduling/checkins#undo",        # Undo check-in entry, not disclosure
        "lakeraven/ehr/scheduling/checkouts#new",        # Check-out form: patient name and times, no clinical record; revisit with Part 2 (#494)
        "lakeraven/ehr/scheduling/checkouts#create",     # Check-out entry, not disclosure
        "lakeraven/ehr/scheduling/checkouts#undo",       # Undo check-out entry, not disclosure
        "lakeraven/ehr/scheduling/no_shows#create",      # No-show entry, not disclosure
        "lakeraven/ehr/scheduling/no_shows#undo",        # Undo no-show entry, not disclosure
        "lakeraven/ehr/scheduling/clinic_settings#show",   # A clinic's settings, letters and default provider: no patient data
        "lakeraven/ehr/scheduling/clinic_settings#edit",   # The same, as a form
        "lakeraven/ehr/scheduling/clinic_settings#update", # Files a clinic's settings; no patient data
        "lakeraven/ehr/scheduling/access_types#index",     # Access types: names, colours, flags; no patient data
        "lakeraven/ehr/scheduling/access_types#new",
        "lakeraven/ehr/scheduling/access_types#create",
        "lakeraven/ehr/scheduling/access_types#edit",
        "lakeraven/ehr/scheduling/access_types#update",
        "lakeraven/ehr/scheduling/holidays#index",         # Holidays: site-wide dates and names; no patient data
        "lakeraven/ehr/scheduling/holidays#create",
        "lakeraven/ehr/scheduling/holidays#remove",
        "lakeraven/ehr/scheduling/resource_groups#index",  # Group names; no patient data
        "lakeraven/ehr/scheduling/resource_groups#new",
        "lakeraven/ehr/scheduling/resource_groups#create",
        "lakeraven/ehr/scheduling/resource_groups#show",   # A group's clinic days: times and patient names, as the clinic day view (scheduling, not clinical)
        "lakeraven/ehr/scheduling/resource_groups#add_member",
        "lakeraven/ehr/scheduling/resource_groups#remove_member",
        "lakeraven/ehr/scheduling/hours#new",            # Clinic hours form: access types, no patient data
        "lakeraven/ehr/scheduling/hours#create",         # Hours entry; a refusal names an appointment time and patient name, no clinical record
        "lakeraven/ehr/pending_referrals#index",         # Pending referrals (#873): date, patient name, status and number; no reason, diagnosis or referred-to; revisit with Part 2 (#494)
        "lakeraven/ehr/test_sessions#create", # Test only
        "lakeraven/ehr/smart_configuration#show", # Discovery
        "lakeraven/ehr/smart_launch#show",    # EHR launch: lists registered apps for a patient named by name only
        "lakeraven/ehr/smart_launch#create",  # EHR launch: mints a launch context, no clinical data
        "lakeraven/ehr/smart_styles#show",    # SMART style: colours and type
        "lakeraven/ehr/capability_statements#show", # Discovery
        "lakeraven/ehr/backend_services#token", # Auth
        "lakeraven/ehr/smart_authorizations#new",    # Auth: checks an app's request, no clinical data
        "lakeraven/ehr/smart_authorizations#show",   # Auth: the approval screen, scopes in plain words
        "lakeraven/ehr/smart_authorizations#decide", # Auth: issues a code, no clinical data
        "lakeraven/ehr/smart_authorizations#patient",        # Auth: the patient picker, empty until searched
        "lakeraven/ehr/smart_authorizations#choose_patient", # Auth: patient search: name, HRN, date of birth, sex, no clinical record
        "lakeraven/ehr/smart_tokens#create",         # Auth
        "lakeraven/ehr/transitions_of_care#create", # Wired separately in #568
        "lakeraven/ehr/ccda_imports#create",  # Ingress
        "lakeraven/ehr/exports#create",       # Status/kickoff, no clinical data
        "lakeraven/ehr/exports#show",         # Status/kickoff
        "lakeraven/ehr/exports#destroy",      # Status/kickoff
        "lakeraven/ehr/patient_contexts#create", # Session context
        "lakeraven/ehr/active_patient_contexts#destroy", # Closes session context, no clinical data
        "lakeraven/ehr/practitioners#index",  # Directory data
        "lakeraven/ehr/practitioners#show",   # Directory data
        "lakeraven/ehr/organizations#show",   # Directory data
        "lakeraven/ehr/locations#index",      # Directory data
        "lakeraven/ehr/locations#show",       # Directory data
        "lakeraven/ehr/value_sets#index",     # Terminology
        "lakeraven/ehr/value_sets#show",      # Terminology
        "lakeraven/ehr/value_sets#expand",    # Terminology
        "lakeraven/ehr/diagnosis_searches#show",    # Terminology: SNOMED CT concepts from RPMS's BSTS, no patient
        "lakeraven/ehr/diagnosis_searches#concept", # Terminology: one concept's detail, no patient
        "lakeraven/ehr/immunization_forecasts#show", # Vaccine names due from RPMS's forecast, or its reason; no Part 2 content; revisit with Part 2 (#494)
        "lakeraven/ehr/measures#index",       # Measure definitions
        "lakeraven/ehr/measures#import"       # Measure definitions
      ].freeze

      WIRED_ACTIONS = [
        "lakeraven/ehr/patients#index",
        "lakeraven/ehr/patients#show",
        "lakeraven/ehr/charts#show",
        "lakeraven/ehr/screenings#index",
        "lakeraven/ehr/screenings#show",
        "lakeraven/ehr/allergy_intolerances#index",
        "lakeraven/ehr/conditions#index",
        "lakeraven/ehr/medication_requests#index",
        "lakeraven/ehr/observations#index",
        "lakeraven/ehr/encounters#index",
        "lakeraven/ehr/service_requests#index",
        "lakeraven/ehr/immunizations#index",
        "lakeraven/ehr/procedures#index",
        "lakeraven/ehr/allergy_intolerances#show",
        "lakeraven/ehr/conditions#show",
        "lakeraven/ehr/medication_requests#show",
        "lakeraven/ehr/observations#show",
        "lakeraven/ehr/service_requests#show",
        "lakeraven/ehr/immunizations#show",
        "lakeraven/ehr/procedures#show",
        "lakeraven/ehr/encounters#show",
        "lakeraven/ehr/coverage_eligibility_requests#create",
        "lakeraven/ehr/measure_reports#index",
        "lakeraven/ehr/audit_events#index",
        "lakeraven/ehr/audit_events#show",
        "lakeraven/ehr/export_files#show",
        "lakeraven/ehr/groups#show"
      ].freeze

      test "completeness: all disclosing FHIR read routes are tested for seam wiring" do
        routes = Lakeraven::EHR::Engine.routes.routes
        controller_actions = routes.map do |r|
          controller = r.defaults[:controller]
          action = r.defaults[:action]
          "#{controller}##{action}" if controller && action
        end.compact.uniq

        untested = controller_actions - ALLOWED_WITHOUT_SEAM - WIRED_ACTIONS

        assert_empty untested, "Found routes that might disclose clinical data but are not explicitly tested for seam wiring or allowlisted."
      end

      test "completeness: all WIRED_ACTIONS are exercised by a WIRED_ENDPOINTS test" do
        tested_actions = WIRED_ENDPOINTS.map do |endpoint|
          path = endpoint[:path] || (endpoint[:dynamic_path] ? instance_exec(&endpoint[:dynamic_path]) : nil)
          route = Rails.application.routes.recognize_path(path, method: endpoint[:method])
          "#{route[:controller]}##{route[:action]}"
        end.compact.uniq

        untested = WIRED_ACTIONS - tested_actions
        assert_empty untested, "Found WIRED_ACTIONS that are not exercised in WIRED_ENDPOINTS"
      end

      test "export fails if patient is not found" do
        post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "99999" }, headers: @headers
        export_body = JSON.parse(response.body)

        get "/lakeraven-ehr/exports/#{export_body['id']}", headers: @headers
        # Wait, Bulk Export specifies 500 or just error status for GET /exports/:id if it failed.
        # Typically it returns 500 with OperationOutcome. Let's just check the response is an error.
        assert_response :error

        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        assert_equal "Export failed", body.dig("issue", 0, "diagnostics")
      end

      test "export fails if a single resource type fetch raises an error" do
        # Method-swap one fetch to raise
        service_class = Lakeraven::EHR::EhiExportService
        original_fetch = service_class.instance_method(:fetch_conditions)

        begin
          service_class.define_method(:fetch_conditions) do |*args|
            raise "Sentinel error during fetch"
          end

          post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1" }, headers: @headers
          export_body = JSON.parse(response.body)

          get "/lakeraven-ehr/exports/#{export_body['id']}", headers: @headers
          assert_response :error

          body = JSON.parse(response.body)
          assert_equal "Export failed", body.dig("issue", 0, "diagnostics")
        ensure
          service_class.define_method(:fetch_conditions, original_fetch)
        end
      end

      test "export honours _type parameter" do
        post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1", _type: "Patient" }, headers: @headers
        export_body = JSON.parse(response.body)
        get "/lakeraven-ehr/exports/#{export_body['id']}", headers: @headers
        manifest = JSON.parse(response.body)

        types = manifest["output"].map { |f| f["type"] }
        assert_includes types, "Patient"
        refute_includes types, "AllergyIntolerance"
        refute_includes types, "Condition"
      end

      test "export supports legacy type parameter" do
        post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1", type: "Patient" }, headers: @headers
        assert_response :accepted
      end

      test "export refuses _type parameter with unsupported resource types with 400 Bad Request" do
        post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1", _type: "Immunization" }, headers: @headers
        assert_response :bad_request

        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        assert_includes body.dig("issue", 0, "diagnostics"), "unsupported resource types: Immunization"
      end

      test "export refuses _since parameter with 400 Bad Request" do
        post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1", _since: "2026-01-01T00:00:00Z" }, headers: @headers
        assert_response :bad_request

        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
        assert_equal "The _since parameter is not supported", body.dig("issue", 0, "diagnostics")
      end

      test "real export completes and yields a downloadable file for every item in manifest" do
        assert @manifest_output.present?, "Expected manifest to contain output files"

        @manifest_output.each do |file_info|
          file_url = file_info["url"]
          assert file_url, "Expected URL for file #{file_info['type']}"
          file_path = URI.parse(file_url).path

          get file_path, headers: @headers
          assert_response :success

          file_ext = File.extname(file_path)
          if file_ext == ".ndjson"
            assert_equal "application/fhir+ndjson", response.media_type
            response.body.each_line do |line|
              next if line.strip.empty?
              resource = JSON.parse(line)
              assert resource["resourceType"], "Expected parsed JSON to have a resourceType"
            end
            assert_includes response.body, "Anderson" if file_info["type"] == "Patient"
          elsif file_ext == ".csv"
            assert_equal "text/csv", response.media_type
            assert_kind_of String, response.body
            assert_includes response.body, "Event Type"
          elsif file_ext == ".json"
            assert_equal "application/json", response.media_type
            assert_kind_of String, response.body
            parsed = JSON.parse(response.body)
            assert_kind_of Hash, parsed
          end
        end
      end

      test "FHIR JSON endpoint fails closed if filter returns empty hash" do
        stub_egress_filter(->(payload) { {} }) do
          get "/lakeraven-ehr/Patient/1", headers: @headers
        end
        assert_response :service_unavailable
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
      end

      test "FHIR JSON endpoint fails closed if filter returns hash without resourceType" do
        stub_egress_filter(->(payload) { { "foo" => 1 } }) do
          get "/lakeraven-ehr/Patient/1", headers: @headers
        end
        assert_response :service_unavailable
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
      end

      test "FHIR JSON endpoint fails closed if filter returns hash with empty resourceType" do
        stub_egress_filter(->(payload) { { "resourceType" => "" } }) do
          get "/lakeraven-ehr/Patient/1", headers: @headers
        end
        assert_response :service_unavailable
        body = JSON.parse(response.body)
        assert_equal "OperationOutcome", body["resourceType"]
      end

      test "Export file fails closed if filter returns invalid NDJSON string" do
        stub_egress_filter(->(payload) { "filter failed" }) do
          get @export_file_path, headers: @headers
        end
        assert_response :service_unavailable
        refute_includes response.body, "resourceType"
      end

      test "Export file allows empty string as valid empty NDJSON" do
        stub_egress_filter(->(payload) { "" }) do
          get @export_file_path, headers: @headers
        end
        assert_response :success
        assert_equal "", response.body
      end

      test "Export file fails closed if seam returns nil for non-NDJSON file" do
        stub_egress_filter(->(payload) { nil }) do
          get @audit_csv_file_path, headers: @headers
        end
        assert_response :service_unavailable
        assert_empty response.body, "Expected no file content when filter returns nil"
      end

      test "Export file fails closed if filter returns non-String for CSV type" do
        stub_egress_filter(->(payload) { { "invalid" => "csv" } }) do
          get @audit_csv_file_path, headers: @headers
        end
        assert_response :service_unavailable
        assert_empty response.body, "Expected no file content when filter returns a non-String for CSV"
      end

      test "Export CSV file fails closed if first line does not match audit headers" do
        stub_egress_filter(->(payload) { "arbitrary text,not,headers\nvalue,value" }) do
          get @audit_csv_file_path, headers: @headers
        end
        assert_response :service_unavailable
      end

      test "Export JSON file fails closed if filter returns scalar or null instead of an object" do
        config_path = @manifest_output.find { |f| f["type"] == "configuration" }&.dig("url")
        config_path = config_path ? URI.parse(config_path).path : "/lakeraven-ehr/exports/#{@export_id}/files/configuration.json"

        # Mock filter to return a scalar JSON string
        stub_egress_filter(->(payload) { "\"just a string\"" }) do
          get config_path, headers: @headers
        end
        assert_response :service_unavailable

        # Mock filter to return JSON null
        stub_egress_filter(->(payload) { "null" }) do
          get config_path, headers: @headers
        end
        assert_response :service_unavailable
      end

      test "HTML chart fails closed if filter returns empty hash" do
        stub_egress_filter(->(payload) { {} }) do
          get "/lakeraven-ehr/patients/1", headers: @headers
        end
        assert_response :service_unavailable
        refute_includes response.body, "117/81"
      end

      test "HTML chart fails closed if filter returns hash without resourceType" do
        stub_egress_filter(->(payload) { { "foo" => 1 } }) do
          get "/lakeraven-ehr/patients/1", headers: @headers
        end
        assert_response :service_unavailable
        refute_includes response.body, "117/81"
      end

            test "HTML chart retains RPMS text for appointments, missing vitals, and units" do
        begin
          RpmsStandIn.answer(RpmsRpc::Encounter, :for_patient, 1, with: [
            { datetime: Date.new(2026, 2, 1), location_ien: 1, location: "Clinic", status: "no show" }
          ])
          # RpmsRpc::Vital.for_patient returns no units piece: the reply has none.
          RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, 1, with: [
            { measurement_ien: 4001, type: "PAIN", value: "4", recorded_date: Time.now },
            { measurement_ien: 4002, type: "T", value: "98.6", recorded_date: Time.now },
            { measurement_ien: 4003, type: "BP", value: "Refused", recorded_date: Time.now }
          ])

          get "/lakeraven-ehr/patients/1", headers: @headers
          assert_response :success

          assert_includes response.body, "No Show", "Expected appointment status to not be relabelled to cancelled"
          refute_match /cancelled/i, response.body, "Expected appointment status to not be relabelled to cancelled"

          assert_includes response.body, "PAIN", "Expected unmapped vital (PAIN) to be rendered"
          assert_includes response.body, "Refused", "Expected non-numeric vital value to be rendered"

          get "/lakeraven-ehr/patients/1.json", headers: @headers
          assert_response :success
          fhir_bundle = JSON.parse(response.body)
          temp_obs = fhir_bundle["entry"].find do |e|
            e.dig("resource", "resourceType") == "Observation" &&
              e.dig("resource", "code", "coding")&.any? { |c| c["code"] == "8310-5" }
          end
          fhir_unit = temp_obs.dig("resource", "valueQuantity", "unit")

          refused_obs = fhir_bundle["entry"].find do |e|
            e.dig("resource", "resourceType") == "Observation" &&
              e.dig("resource", "code", "coding")&.any? { |c| c["code"] == "85354-9" }
          end
          assert_equal "Refused", refused_obs.dig("resource", "valueString")

          get "/lakeraven-ehr/patients/1", headers: @headers
          assert_response :success
          html = Nokogiri::HTML(response.body)
          vital_div = html.css("[data-vital]").find { |div| div.at_css("dt")&.text == "Body Temperature" }
          html_unit = vital_div.at_css("[data-vital-unit]")&.text

          # The chart shows the FHIR unit as a clinician reads it (#976).
          assert_equal Observation.display_unit(fhir_unit).to_s, html_unit.to_s, "Expected HTML chart unit to be the FHIR JSON unit, for display"
        ensure
          # Back to the baseline every test starts from.
          RpmsStandIn.install_baseline!
        end
      end

      test "failed export status does not leak raw exception text" do
        service_class = EhiExportService
        original_export = service_class.instance_method(:export)

        begin
          service_class.define_method(:export) do |*args, **kwargs|
            raise "SENTINEL-PHI-123: Database connection failed"
          end

          post "/lakeraven-ehr/exports", params: { export_type: "patient", patient_dfn: "1" }, headers: @headers
          export_body = JSON.parse(response.body)
          failed_export_id = export_body["id"]

          get "/lakeraven-ehr/exports/#{failed_export_id}", headers: @headers

          assert_response :error
          refute_includes response.body, "SENTINEL-PHI-123", "Expected failed export status not to leak raw exception text"
        ensure
          service_class.define_method(:export, original_export)
        end
      end

      # Table-driven tests for each wired endpoint that can be successfully invoked with seeded data.
      # Note: Many /:id show routes (like AllergyIntolerance/:id) are omitted here because
      # we do not have seeded data for those specific resource IDs. We use the nearest real path
      # (the index search route) to verify the seam is wired for that controller, rather than inventing IDs that return 404.
      # One problem for patient 1, as RpmsRpc::Problem.for_patient returns it.
      DIABETES = { ien: "7", description: "Diabetes", status: "A", icd_code: "E11.9", inactive_icd: false }.freeze

      WIRED_ENDPOINTS = [
        { path: "/lakeraven-ehr/Patient", method: :get, params: { name: "Anderson" } },
        { path: "/lakeraven-ehr/Patient/1", method: :get },
        # POST /Patient requires an RPC response to register a patient, which isn't seeded data
        { path: "/lakeraven-ehr/AllergyIntolerance", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/Condition", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/MedicationRequest", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/Observation", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/Encounter", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/ServiceRequest", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/Immunization", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/Procedure", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/AllergyIntolerance/1-7", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, 1,
            with: { assessed: true, nka: false,
                    allergies: [ { ien: "7", allergen: "Penicillin", severity: nil, signs: nil, altered: false } ] })
        } },
        { path: "/lakeraven-ehr/Condition/1-7", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [ DIABETES ])
        } },
        { path: "/lakeraven-ehr/MedicationRequest/1-7R-O", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1,
            with: [ { order_id: "7R;O", type: "OP", name: "METFORMIN 500MG TAB", status: "ACTIVE",
                      stop_date: Date.new(2027, 12, 31), instructions: [], comments: [] } ])
        } },
        { path: "/lakeraven-ehr/Observation/1-8", method: :get },
        { path: "/lakeraven-ehr/ServiceRequest/1-7", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "7", status: "A", purpose: "Cardiology" } ])
        } },
        { path: "/lakeraven-ehr/Immunization/1-7", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Immunization, :for_patient, 1, with: [ { ien: "7", vaccine_display: "Influenza" } ])
        } },
        { path: "/lakeraven-ehr/Procedure/1-7", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Procedure, :for_patient, 1, with: [ { ien: "7", name: "Office visit" } ])
        } },
        { path: "/lakeraven-ehr/Encounter/1-7", method: :get, setup: -> {
          RpmsStandIn.answer(RpmsRpc::Encounter, :visits, 1,
            with: [ { location: "Clinic", category: "AMBULATORY", visit_ien: 7, location_ien: 1, service_category: "A" } ])
        } },
        { path: "/lakeraven-ehr/CoverageEligibilityRequest", method: :post, params: { patient_dfn: "1", coverage_type: "medicaid" } },
        { path: "/lakeraven-ehr/MeasureReport", method: :get, params: { patient: "1" } },
        { path: "/lakeraven-ehr/AuditEvent", method: :get },
        { name: "AuditEvent show", dynamic_path: -> { "/lakeraven-ehr/AuditEvent/#{@audit_event.id}" }, method: :get },
        { name: "exports file show", dynamic_path: -> { @export_file_path }, method: :get },
        { path: "/lakeraven-ehr/patients/1.json", method: :get },
        { path: "/lakeraven-ehr/patients/1/screenings", method: :get, session_auth: true,
          setup: -> {
            app = Doorkeeper::Application.find_or_create_by!(name: Lakeraven::EHR::SmartAuthentication::BROWSER_SSO_APP_NAME) do |a|
              a.redirect_uri = "https://example.test/callback"
              a.scopes = "user/QuestionnaireResponse.read user/QuestionnaireResponse.write"
              a.confidential = true
            end
            #

            token = Doorkeeper::AccessToken.create!(
              application: app,
              scopes: "user/QuestionnaireResponse.read user/QuestionnaireResponse.write",
              resource_owner_id: "99999",
              expires_in: 3600
            )
            token.update_column(:browser_session, true) if token.has_attribute?(:browser_session)

            post "/lakeraven-ehr/test_session", params: {
              duz: "99999", user_type: "provider",
              smart_token: token.plaintext_token || token.token
            }

            # Like ScreeningsControllerTest: the patient-context POST needs a real CSRF token.
            @forgery_was = ActionController::Base.allow_forgery_protection if @forgery_was.nil?
            ActionController::Base.allow_forgery_protection = true
            get "/lakeraven-ehr/login"
            csrf_token = css_select("meta[name=csrf-token]").first&.[]("content")

            post "/lakeraven-ehr/patients/1/context", params: { authenticity_token: csrf_token }

            Lakeraven::EHR::ScreeningResponse.where(patient_dfn: "1").delete_all
            Lakeraven::EHR::ScreeningResponse.create!(
              patient_dfn: "1",
              encounter_ien: "2090061",
              instrument_key: "phq-9",
              answers: Lakeraven::EHR::ScreeningInstrument::PHQ9.link_ids.index_with { 1 },
              total_score: 9,
              severity_band: "mild",
              effective_at: Time.utc(2026, 3, 1),
              source: "clinician",
              administered_by: "99999",
              safety_flagged: true,
              safety_acknowledged_at: Time.utc(2026, 3, 1),
              safety_acknowledged_by: "99999"
            )
          }
        },
        { name: "screenings show", dynamic_path: -> { "/lakeraven-ehr/patients/1/screenings/#{(Lakeraven::EHR::ScreeningResponse.last&.id || 1)}" }, method: :get, session_auth: true,
          setup: -> {
            app = Doorkeeper::Application.find_or_create_by!(name: Lakeraven::EHR::SmartAuthentication::BROWSER_SSO_APP_NAME) do |a|
              a.redirect_uri = "https://example.test/callback"
              a.scopes = "user/QuestionnaireResponse.read user/QuestionnaireResponse.write"
              a.confidential = true
            end
            #

            token = Doorkeeper::AccessToken.create!(
              application: app,
              scopes: "user/QuestionnaireResponse.read user/QuestionnaireResponse.write",
              resource_owner_id: "99999",
              expires_in: 3600
            )
            token.update_column(:browser_session, true) if token.has_attribute?(:browser_session)

            post "/lakeraven-ehr/test_session", params: {
              duz: "99999", user_type: "provider",
              smart_token: token.plaintext_token || token.token
            }

            # Like ScreeningsControllerTest: the patient-context POST needs a real CSRF token.
            @forgery_was = ActionController::Base.allow_forgery_protection if @forgery_was.nil?
            ActionController::Base.allow_forgery_protection = true
            get "/lakeraven-ehr/login"
            csrf_token = css_select("meta[name=csrf-token]").first&.[]("content")

            post "/lakeraven-ehr/patients/1/context", params: { authenticity_token: csrf_token }

            Lakeraven::EHR::ScreeningResponse.where(patient_dfn: "1").delete_all
            Lakeraven::EHR::ScreeningResponse.create!(
              patient_dfn: "1",
              encounter_ien: "2090061",
              instrument_key: "phq-9",
              answers: Lakeraven::EHR::ScreeningInstrument::PHQ9.link_ids.index_with { 1 },
              total_score: 9,
              severity_band: "mild",
              effective_at: Time.utc(2026, 3, 1),
              source: "clinician",
              administered_by: "99999",
              safety_flagged: true,
              safety_acknowledged_at: Time.utc(2026, 3, 1),
              safety_acknowledged_by: "99999"
            )
          }
        },
        { name: "groups show", dynamic_path: -> { "/lakeraven-ehr/Group/cohort-synthetic-egress-a" }, method: :get,
          setup: -> {
            group_id = "cohort-synthetic-egress-a"
            ::Lakeraven::EHR::FhirGroupMember.where(group_id: group_id).delete_all
            ::Lakeraven::EHR::FhirGroupMember.create!(group_id: group_id, patient_dfn: "2")
            ::Lakeraven::EHR::FhirGroupMember.create!(group_id: group_id, patient_dfn: "1")
          }
        }
      ].freeze

      # Medication, DiagnosticReport and CarePlan were routed with no
      # controller, and Encounter's show with no action, so each raised (#574).
      # They are not routed now. Adding one back puts its action in front of
      # the completeness test above, which then requires it to be wired or
      # allowlisted.
      %w[
        /lakeraven-ehr/Medication /lakeraven-ehr/Medication/1
        /lakeraven-ehr/DiagnosticReport /lakeraven-ehr/DiagnosticReport/1
        /lakeraven-ehr/CarePlan /lakeraven-ehr/CarePlan/1
        /lakeraven-ehr/Encounter/1
      ].each do |path|
        test "#{path} is not routed and serves nothing" do
          get path, params: { patient: "1" }, headers: @headers

          assert_response :not_found
          refute_includes response.body, "Anderson", "Expected not to serve patient data"
        end
      end

      test "HTML chart calls Part2EgressFilter and reflects filter output" do
        # 1. Verify it appears with the real filter
        get "/lakeraven-ehr/patients/1", headers: @headers
        assert_response :success
        assert_includes response.body, "117/81"

        # 2. Mock filter to return an empty bundle and verify it's gone
        calls = 0
        stub_egress_filter(->(payload) {
          calls += 1
          { "resourceType" => "Bundle", "type" => "searchset", "entry" => [] }
        }) do
          get "/lakeraven-ehr/patients/1", headers: @headers
        end

        assert_response :success
        assert_operator calls, :>=, 1, "HTML chart must invoke Part2EgressFilter"
        refute_includes response.body, "117/81", "Expected clinical content to be removed when filter returns empty bundle"
      end

      test "HTML chart fails closed if seam returns nil" do
        stub_egress_filter(->(payload) { nil }) do
          get "/lakeraven-ehr/patients/1", headers: @headers
        end

        assert_response :service_unavailable
        refute_includes response.body, "117/81"
      end

      test "screenings never invent a score when filter removes the score Observation" do
        endpoint = WIRED_ENDPOINTS.find { |e| e[:name] == "screenings show" }
        instance_exec(&endpoint[:setup])
        path = instance_exec(&endpoint[:dynamic_path])

        stub_egress_filter(->(payload) {
          if payload.is_a?(Hash)
            payload = payload.deep_dup.deep_stringify_keys
            if payload["resourceType"] == "Bundle"
              payload["entry"].reject! { |e| e.dig("resource", "resourceType") == "Observation" }

              # Also remove PHQ-9 item 9 to test safety flag
              q_response = payload["entry"].find { |e| e.dig("resource", "resourceType") == "QuestionnaireResponse" }
              if q_response && q_response["resource"]["item"]
                q_response["resource"]["item"].reject! { |item| item["linkId"] == Lakeraven::EHR::ScreeningInstrument::PHQ9.safety_link_id }
              end
            end
          end
          payload
        }) do
          get path
        end

        assert_response :success
        # Score should be withheld
        assert_select ".screening-score__total", text: /9/, count: 0
        assert_select ".screening-score__number", text: /9/, count: 0
        assert_select "tfoot tr td", text: /9/, count: 0
        assert_select ".screening-score__band", text: /Mild/, count: 0
        assert_select ".screening-score__total", text: /Withheld/

        # Safety flag should not be derived from partial answers
        refute_includes response.body, "Self-harm response recorded"
      end
      test "the screenings self-harm banner is not shown when filter changes item 9 answer to zero-valued choice" do
        endpoint = WIRED_ENDPOINTS.find { |e| e[:name] == "screenings show" }
        instance_exec(&endpoint[:setup])
        path = instance_exec(&endpoint[:dynamic_path])

        stub_egress_filter(->(payload) {
          if payload.is_a?(Hash)
            payload = payload.deep_dup.deep_stringify_keys
            if payload["resourceType"] == "Bundle"
              q_response = payload["entry"].find { |e| e.dig("resource", "resourceType") == "QuestionnaireResponse" }
              if q_response && q_response["resource"]["item"]
                item9 = q_response["resource"]["item"].find { |item| item["linkId"] == Lakeraven::EHR::ScreeningInstrument::PHQ9.safety_link_id }
                if item9 && item9["answer"] && item9["answer"].first
                  item9["answer"].first["valueInteger"] = 0
                end
              end
            end
          end
          payload
        }) do
          get path
        end

        assert_response :success
        refute_includes response.body, "Self-harm response recorded"
      end

      test "the screenings self-harm banner is shown when filter keeps item 9 with nonzero answer" do
        endpoint = WIRED_ENDPOINTS.find { |e| e[:name] == "screenings show" }
        instance_exec(&endpoint[:setup])
        path = instance_exec(&endpoint[:dynamic_path])

        stub_egress_filter(->(payload) {
          if payload.is_a?(Hash)
            payload = payload.deep_dup.deep_stringify_keys
            if payload["resourceType"] == "Bundle"
              q_response = payload["entry"].find { |e| e.dig("resource", "resourceType") == "QuestionnaireResponse" }
              if q_response && q_response["resource"]["item"]
                item9 = q_response["resource"]["item"].find { |item| item["linkId"] == Lakeraven::EHR::ScreeningInstrument::PHQ9.safety_link_id }
                if item9 && item9["answer"] && item9["answer"].first
                  item9["answer"].first["valueInteger"] = 1
                end
              end
            end
          end
          payload
        }) do
          get path
        end

        assert_response :success
        assert_includes response.body, "Self-harm response recorded"
      end

      # Group#show lists Patient/{dfn} references, not full Patient resources, but
      # each reference still identifies a patient on the wire. The same contract
      # as Patient search applies: render_fhir_egress sends Part2EgressFilter's
      # return value verbatim (see GET /Patient table rows), so a withheld patient
      # must disappear from member[] and quantity must match — not a silent partial
      # list with the pre-filter count.
      test "Group member references reflect Part2EgressFilter output for restricted patients" do
        endpoint = WIRED_ENDPOINTS.find { |e| e[:name] == "groups show" }
        instance_exec(&endpoint[:setup])
        path = instance_exec(&endpoint[:dynamic_path])

        stub_egress_filter(->(payload) {
          next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

          filtered = payload.deep_dup.deep_stringify_keys
          filtered["member"].reject! { |member| member.dig("entity", "reference") == "Patient/1" }
          filtered
        }) do
          get path, headers: @headers
        end

        assert_response :success
        body = JSON.parse(response.body)
        references = body.fetch("member").map { |member| member.dig("entity", "reference") }
        refute_includes references, "Patient/1"
        assert_includes references, "Patient/2"
        assert_equal references.length, body["quantity"]
      end

      test "Group read returns the same not-found as an unknown cohort when Part2EgressFilter withholds every member" do
        endpoint = WIRED_ENDPOINTS.find { |e| e[:name] == "groups show" }
        instance_exec(&endpoint[:setup])
        path = instance_exec(&endpoint[:dynamic_path])
        unknown_path = "/lakeraven-ehr/Group/cohort-synthetic-egress-unknown"

        get unknown_path, headers: @headers
        unknown = [ response.status, JSON.parse(response.body) ]

        stub_egress_filter(->(payload) {
          next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

          filtered = payload.deep_dup.deep_stringify_keys
          filtered["member"] = []
          filtered
        }) do
          get path, headers: @headers
        end

        filtered_all = [ response.status, JSON.parse(response.body) ]
        assert_equal unknown, filtered_all,
                     "withholding every member must match unknown-cohort not-found, not 200 with an empty member list"
      end

      test "Group read matches unknown cohort when Part2EgressFilter drops the member key" do
        with_groups_show_endpoint do |path, unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            payload.deep_dup.tap { |filtered| filtered.delete("member") }
          }) do
            get path, headers: @headers
          end

          assert_not_equal 200, response.status
          assert_equal unknown, [ response.status, JSON.parse(response.body) ]
        end
      end

      test "Group read matches unknown cohort when Part2EgressFilter returns symbol-keyed empty member" do
        with_groups_show_endpoint do |path, unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            {
              resourceType: "Group",
              id: payload["id"],
              type: "person",
              actual: true,
              member: []
            }
          }) do
            get path, headers: @headers
          end

          assert_not_equal 200, response.status
          assert_equal unknown, [ response.status, JSON.parse(response.body) ]
        end
      end

      test "Group read quantity follows symbol-keyed Part2EgressFilter member list" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            symbolized = payload.deep_dup.deep_symbolize_keys
            symbolized[:member].reject! { |member| member.dig(:entity, :reference) == "Patient/1" }
            symbolized
          }) do
            get path, headers: @headers
          end

          assert_response :success
          body = JSON.parse(response.body)
          assert_equal 1, body.fetch("member").length
          assert_equal 1, body.fetch("quantity")
          assert_equal "Patient/2", body.dig("member", 0, "entity", "reference")
          refute_includes body["member"].map { |m| m.dig("entity", "reference") }, "Patient/1"
        end
      end

      test "Group read fails closed when Part2EgressFilter member is not an Array" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            payload.deep_dup.merge("member" => "not-an-array")
          }) do
            get path, headers: @headers
          end

          assert_not_equal 200, response.status
          assert_response :service_unavailable
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_equal "exception", body.dig("issue", 0, "code")
          assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
        end
      end

      test "Group read quantity equals member array length in rendered body for ordinary filtered payload" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            filtered = payload.deep_dup.deep_stringify_keys
            filtered["member"].reject! { |member| member.dig("entity", "reference") == "Patient/1" }
            filtered
          }) do
            get path, headers: @headers
          end

          assert_response :success
          body = JSON.parse(response.body)
          assert_equal body.fetch("member").length, body.fetch("quantity")
        end
      end

      test "Group read refuses Part2EgressFilter output with both string and symbol member keys (string member first)" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            filtered = payload.deep_dup.deep_stringify_keys
            one_member = [ filtered["member"].last ]
            two_members = filtered["member"]
            {
              "resourceType" => "Group",
              "id" => filtered["id"],
              "type" => "person",
              "actual" => true,
              "member" => one_member,
              member: two_members
            }
          }) do
            get path, headers: @headers
          end

          assert_response :service_unavailable
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_equal "exception", body.dig("issue", 0, "code")
          assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
          refute_includes response.body, "Patient/"
        end
      end

      test "Group read refuses Part2EgressFilter output with both string and symbol member keys (symbol member first)" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            filtered = payload.deep_dup.deep_stringify_keys
            one_member = [ filtered["member"].last ]
            two_members = filtered["member"]
            {
              resourceType: "Group",
              id: filtered["id"],
              type: "person",
              actual: true,
              member: two_members,
              "member" => one_member
            }
          }) do
            get path, headers: @headers
          end

          assert_response :service_unavailable
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_equal "exception", body.dig("issue", 0, "code")
          assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
          refute_includes response.body, "Patient/"
        end
      end

      test "Group read refuses Part2EgressFilter output when resourceType is lowercase group with empty member" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            filtered = payload.deep_dup.deep_stringify_keys
            filtered.merge("resourceType" => "group", "member" => [])
          }) do
            get path, headers: @headers
          end

          assert_response :service_unavailable
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_equal "exception", body.dig("issue", 0, "code")
          assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
          refute_includes response.body, "Patient/"
        end
      end

      test "Group read refuses Part2EgressFilter output when resourceType is lowercase group with members" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            filtered = payload.deep_dup.deep_stringify_keys
            filtered.merge("resourceType" => "group")
          }) do
            get path, headers: @headers
          end

          assert_response :service_unavailable
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_equal "exception", body.dig("issue", 0, "code")
          assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
          refute_includes response.body, "Patient/"
        end
      end

      test "Group read refuses Part2EgressFilter output when resourceType is Patient with members" do
        with_groups_show_endpoint do |path, _unknown|
          stub_egress_filter(->(payload) {
            next payload unless payload.is_a?(Hash) && payload["resourceType"] == "Group"

            filtered = payload.deep_dup.deep_stringify_keys
            filtered.merge("resourceType" => "Patient")
          }) do
            get path, headers: @headers
          end

          assert_response :service_unavailable
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          assert_equal "exception", body.dig("issue", 0, "code")
          assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
          refute_includes response.body, "Patient/"
        end
      end

      WIRED_ENDPOINTS.each do |endpoint|
        test_name = endpoint[:name] || endpoint[:path]

        test "seam is invoked and response reflects change for #{endpoint[:method].to_s.upcase} #{test_name}" do
          instance_exec(&endpoint[:setup]) if endpoint[:setup]
          path = endpoint[:dynamic_path] ? instance_exec(&endpoint[:dynamic_path]) : endpoint[:path]

          is_html = path.include?("/patients/") && !path.end_with?(".json")

          call_proc = -> {
            if endpoint[:method] == :post
              post path, params: endpoint[:params], headers: @headers.merge("Content-Type" => endpoint[:content_type] || "application/x-www-form-urlencoded")
            else
              get path, params: endpoint[:params], headers: (endpoint[:session_auth] ? {} : @headers)
            end
          }

          if is_html
            call_proc.call
            assert_response :success
            assert_includes response.body, "Mild", "Expected seeded data (mild) to appear before filtering"

            calls = 0
            stub_egress_filter(->(payload) {
              calls += 1
              { "resourceType" => "Bundle", "type" => "searchset", "entry" => [] }
            }) do
              call_proc.call
            end

            assert_response :success, "Expected successful response but got #{response.status}. Body: #{response.body}"
            assert_operator calls, :>=, 1, "HTML endpoint must invoke Part2EgressFilter"
            refute_includes response.body, "Mild", "Expected clinical content to be removed when filter returns empty bundle"
          else
            marker = { "resourceType" => "Basic", "id" => "FILTER-MARKER" }
            marker_ndjson = "{\"resourceType\":\"Basic\",\"id\":\"FILTER-MARKER\"}\n"

            filter_proc = ->(payload) {
              if payload.is_a?(String)
                marker_ndjson
              else
                marker
              end
            }

            if test_name == "groups show"
              # Group read egresses only a Group; anything else from the filter is refused, so the
              # seam is shown by the refusal. Group-shaped seam reflection is covered by
              # "Group member references reflect Part2EgressFilter output for restricted patients".
              calls = 0
              stub_egress_filter(->(payload) {
                calls += 1
                filter_proc.call(payload)
              }) do
                call_proc.call
              end

              assert_operator calls, :>=, 1
              assert_response :service_unavailable
              body = JSON.parse(response.body)
              assert_equal "OperationOutcome", body["resourceType"]
              assert_equal "exception", body.dig("issue", 0, "code")
              assert_equal "Part 2 egress filter did not return a FHIR payload", body.dig("issue", 0, "diagnostics")
              refute_includes response.body, "Patient/"
              refute_includes response.body, "FILTER-MARKER"
            else
              stub_egress_filter(filter_proc) do
                call_proc.call
              end

              assert_response :success, "Expected successful response but got #{response.status}. Body: #{response.body}"

              if test_name == "exports file show"
                assert_equal marker_ndjson, response.body, "Expected export file body to exactly equal the marker NDJSON"
              else
                body = JSON.parse(response.body)
                assert_equal marker, body, "Expected parsed JSON body to exactly equal the marker hash"
              end
            end
          end
        end

        test "fails closed if seam returns nil for #{endpoint[:method].to_s.upcase} #{test_name}" do
          path = nil
          stub_egress_filter(->(payload) { nil }) do
            call_proc = -> {
              if endpoint[:method] == :post
                post path, params: endpoint[:params], headers: @headers.merge("Content-Type" => endpoint[:content_type] || "application/x-www-form-urlencoded")
              else
                get path, params: endpoint[:params], headers: (endpoint[:session_auth] ? {} : @headers)
              end
            }

            instance_exec(&endpoint[:setup]) if endpoint[:setup]
            path = endpoint[:dynamic_path] ? instance_exec(&endpoint[:dynamic_path]) : endpoint[:path]
            call_proc.call
          end

          assert_response :service_unavailable
          if test_name == "exports file show"
            refute_includes response.body, "resourceType"
          else
            body = JSON.parse(response.body)
            assert_equal "OperationOutcome", body["resourceType"]
            refute body.key?("entry")
            refute_includes response.body, "Anderson"
          end
        end
      end

      # 42 CFR § 2.32 (#909): no redisclosure path can omit the notice. Every
      # non-HTML wired endpoint is driven with its own payload labelled Part 2
      # on the way into the REAL filter. The response is the notice on every
      # labelled resource, or a 503 with no clinical content.
      #
      # The HTML rows (the screenings pages; the chart page has its own tests
      # above) are excluded from that claim, and are named for what they do
      # prove. A page shown to the program's own workforce is a USE of the
      # record inside the program, not a redisclosure to an outside
      # recipient, so § 2.32 does not require the page to render the notice
      # and these tests do not look for it in the HTML. They assert only on
      # the filter output: the view is handed noticed data, or the filter
      # refused and nothing is rendered.
      WIRED_ENDPOINTS.each do |endpoint|
        test_name = endpoint[:name] || endpoint[:path]
        # Known when the test is named, before a dynamic path is built: the
        # HTML rows are the browser-session ones. Checked against the path
        # inside the test, so a row that is named wrongly fails.
        html_row = endpoint[:session_auth] ? true : false
        claim = if html_row
          "Part 2-labelled payload: HTML use path hands the view only noticed or refused data for"
        else
          "Part 2-labelled payload leaves noticed or not at all for"
        end

        test "#{claim} #{endpoint[:method].to_s.upcase} #{test_name}" do
          instance_exec(&endpoint[:setup]) if endpoint[:setup]
          path = endpoint[:dynamic_path] ? instance_exec(&endpoint[:dynamic_path]) : endpoint[:path]
          is_html = path.include?("/patients/") && !path.end_with?(".json")
          assert_equal html_row, is_html,
            "#{test_name}: the test name says #{html_row ? 'HTML use' : 'redisclosure'} but the path #{path} says otherwise"

          results = []
          with_part2_labelled_egress(results) do
            request_wired_endpoint(endpoint, path)
          end

          refute_empty results, "#{test_name} did not hand a payload to Part2EgressFilter"
          if is_html
            # Workforce use, not a redisclosure (see above): the page is not
            # required to show the notice. What the view is given is what
            # the real filter returned: noticed, or nothing.
            assert_part2_html_noticed_or_refused(test_name, results)
          else
            assert_part2_noticed_or_refused(test_name, ndjson: test_name == "exports file show")
          end
        end
      end

      # The proof above accepts a 503, so a filter that refused everything
      # would pass it. These rows have nothing in them that calls for a
      # refusal: a labelled read, search and export file must be SERVED, with
      # the notice on them.
      PART2_SERVED_ROWS = [ "/lakeraven-ehr/Patient/1", "/lakeraven-ehr/Condition", "exports file show" ].freeze

      # The same rows again with the sensitivity code alone and no system
      # (`{ "code" => "SUD" }`): a label that is not 42CFRPart2 is served
      # with the notice at the endpoint too, not only in the filter's tests.
      PART2_SERVED_LABELS = {
        "Part 2-labelled" => nil,
        "SUD-labelled (code only, no system)" => { "code" => "SUD" }.freeze
      }.freeze

      PART2_SERVED_ROWS.product(PART2_SERVED_LABELS.to_a).each do |row, (label_name, label)|
        test "#{label_name} payload is served with the notice, not refused, for GET #{row}" do
          endpoint = WIRED_ENDPOINTS.find { |candidate| (candidate[:name] || candidate[:path]) == row && candidate[:method] == :get }
          assert endpoint, "#{row} is no longer a WIRED_ENDPOINTS row; name its replacement here"
          instance_exec(&endpoint[:setup]) if endpoint[:setup]
          # A search with a match in it, so the label is on an entry and not
          # only on an empty Bundle.
          RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [ DIABETES ]) if label
          path = endpoint[:dynamic_path] ? instance_exec(&endpoint[:dynamic_path]) : endpoint[:path]
          ndjson = row == "exports file show"

          results = []
          with_part2_labelled_egress(results, label: label || PART2_TEST_LABEL) { request_wired_endpoint(endpoint, path) }

          refute_empty results, "#{row} did not hand a payload to Part2EgressFilter"
          refute results.any?(&:nil?), "#{row}: the filter refused a labelled payload it can notice"
          assert_response :ok, "#{row}: a labelled payload must be served with the notice. Body: #{response.body[0, 300]}"
          resources = ndjson ? part2_ndjson_resources(response.body) : [ JSON.parse(response.body) ]
          refute_empty resources, "#{row}: the response has no resource in it"
          labelled = resources.flat_map { |resource| part2_labelled_resources(resource) }
          refute_empty labelled, "#{row}: the response has no Part 2-labelled resource, so the label was lost"
          labelled.each { |resource| assert_part2_noticed(resource, row) }
          if label
            carried = labelled.reject { |resource| resource["resourceType"] == "Bundle" }
            refute_empty carried, "#{row}: no resource in the response carries the #{label.inspect} label"
            carried.each do |resource|
              assert_includes resource.dig("meta", "security"), label, "#{row}: the label itself must still be on the resource"
            end
          end
          if ndjson
            assert_equal resources.size, labelled.size, "#{row}: every line was labelled, so every line is noticed"
          else
            assert_part2_noticed(resources.first, row)
          end
        end
      end

      test "the Part 2 test helper matches a label the way the filter does" do
        [ "42cfrpart2", "SUD ", " eth", "\u00A0SUD", "ETHUD\u200B", "\uFEFFOPIOIDUD", :ETH ].each do |code|
          assert part2_labelled?({ "meta" => { "security" => [ { "code" => code } ] } }), "#{code.inspect} is a Part 2 label"
        end
        [ "N", "SUDS", "METH", nil, "" ].each do |code|
          refute part2_labelled?({ "meta" => { "security" => [ { "code" => code } ] } }), "#{code.inspect} is not a Part 2 label"
        end
      end

      test "Part 2 notice survives _elements subsetting of a search Bundle" do
        # A search with a match in it: an empty Bundle has no entry to subset.
        RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [ DIABETES ])
        results = []
        with_part2_labelled_egress(results) do
          get "/lakeraven-ehr/Condition", params: { patient: "1", _elements: "code" }, headers: @headers
        end

        refute_empty results, "Condition search did not hand a payload to Part2EgressFilter"
        # Survival, not refusal: a 503 here would prove nothing about
        # _elements. The subsetted Bundle is served, and it and every entry
        # still carry the notice.
        refute results.any?(&:nil?), "the filter refused a labelled search Bundle it can notice"
        assert_response :ok, "a labelled _elements search must be served with the notice. Body: #{response.body[0, 300]}"
        bundle = JSON.parse(response.body)
        assert_equal "Bundle", bundle["resourceType"]
        assert_part2_noticed(bundle, "Condition search with _elements")
        entries = Array(bundle["entry"]).filter_map { |entry| entry["resource"] }
        refute_empty entries, "the _elements search returned no entry, so survival on an entry cannot be proved"
        entries.each do |resource|
          assert part2_labelled?(resource), "#{resource['resourceType']}/#{resource['id']}: the Part 2 label was lost in _elements subsetting"
          assert_part2_noticed(resource, "Condition search with _elements")
          refute resource.key?("clinicalStatus"), "_elements=code was not applied, so this proves nothing about subsetting"
        end
      end

      private

      def with_groups_show_endpoint
        endpoint = WIRED_ENDPOINTS.find { |e| e[:name] == "groups show" }
        instance_exec(&endpoint[:setup])
        path = instance_exec(&endpoint[:dynamic_path])
        unknown_path = "/lakeraven-ehr/Group/cohort-synthetic-egress-unknown"

        get unknown_path, headers: @headers
        unknown = [ response.status, JSON.parse(response.body) ]

        yield path, unknown
      end

      # session_auth rows (screenings) authenticate through the browser session
      # their setup opens; the class's system bearer token would replace it.
      def stub_egress_filter(implementation)
        filter = Part2EgressFilter.singleton_class
        original = filter.instance_method(:call)
        filter.define_method(:call, &implementation)
        yield
      ensure
        filter.define_method(:call, original)
      end

      PART2_TEST_LABEL = {
        "system" => "http://terminology.hl7.org/CodeSystem/v3-ActCode",
        "code" => "42CFRPart2"
      }.freeze

      def request_wired_endpoint(endpoint, path)
        if endpoint[:method] == :post
          post path, params: endpoint[:params],
            headers: @headers.merge("Content-Type" => endpoint[:content_type] || "application/x-www-form-urlencoded")
        else
          get path, params: endpoint[:params], headers: (endpoint[:session_auth] ? {} : @headers)
        end
      end

      # Labels every FHIR resource in the payload as Part 2, then runs the
      # REAL Part2EgressFilter.call on it. `results` collects what the real
      # filter returned.
      def with_part2_labelled_egress(results = [], label: PART2_TEST_LABEL, &block)
        @part2_test_label = label
        real = Part2EgressFilter.singleton_class.instance_method(:call).bind(Part2EgressFilter)
        test = self # define_method runs the lambda with the filter class as self
        stub_egress_filter(->(payload) {
          result = real.call(test.send(:part2_label_payload, payload))
          results << result
          result
        }, &block)
      end

      def part2_label_payload(payload)
        case payload
        when Hash then part2_label_resource(payload)
        when String then payload.each_line.map { |line| part2_label_ndjson_line(line) }.join
        else payload
        end
      end

      def part2_label_ndjson_line(line)
        parsed = JSON.parse(line)
        return line unless fhir_resource_hash?(parsed)

        part2_label_resource(parsed).to_json + (line.end_with?("\n") ? "\n" : "")
      rescue JSON::ParserError
        line
      end

      def fhir_resource_hash?(value)
        return false unless value.is_a?(Hash)

        type = value["resourceType"] || value[:resourceType]
        type.is_a?(String) && !type.empty?
      end

      # The resource and each Bundle entry resource, in the key style
      # (string or symbol) the payload already uses. The caller's hash is
      # left alone.
      def part2_label_resource(resource)
        return resource unless fhir_resource_hash?(resource)

        symbols = resource.key?(:resourceType)
        key = ->(name) { symbols ? name.to_sym : name }
        test_label = @part2_test_label || PART2_TEST_LABEL
        label = symbols ? test_label.transform_keys(&:to_sym) : test_label.dup

        labelled = resource.dup
        meta = labelled[key.("meta")].is_a?(Hash) ? labelled[key.("meta")].dup : {}
        meta[key.("security")] = Array(meta[key.("security")]) + [ label ]
        labelled[key.("meta")] = meta

        entries = labelled[key.("entry")]
        if entries.is_a?(Array)
          labelled[key.("entry")] = entries.map do |entry|
            next entry unless entry.is_a?(Hash)

            entry_key = entry.key?(:resource) ? :resource : "resource"
            entry.merge(entry_key => part2_label_resource(entry[entry_key]))
          end
        end
        labelled
      end

      # A success whose every labelled resource is noticed, or a 503 with no
      # clinical content. A success with no labelled resource in it means the
      # label was lost on the way out, which is a failure too.
      def assert_part2_noticed_or_refused(row, ndjson:)
        if response.status == 503
          assert_part2_refusal_has_no_clinical_content(ndjson: ndjson)
          return
        end

        assert_response :success, "#{row}: expected success or 503, got #{response.status}. Body: #{response.body[0, 300]}"
        resources = ndjson ? part2_ndjson_resources(response.body) : [ JSON.parse(response.body) ]
        labelled = resources.flat_map { |resource| part2_labelled_resources(resource) }
        refute_empty labelled, "#{row}: the response has no Part 2-labelled resource, so the notice cannot be proved"
        labelled.each { |resource| assert_part2_noticed(resource, row) }
      end

      def assert_part2_html_noticed_or_refused(row, results)
        if results.any?(&:nil?)
          assert_response :service_unavailable, "#{row}: the filter refused, so the page must not render"
          return
        end

        results.each do |result|
          labelled = part2_labelled_resources(result.deep_stringify_keys)
          refute_empty labelled, "#{row}: the filter returned no Part 2-labelled resource, so the notice cannot be proved"
          labelled.each { |resource| assert_part2_noticed(resource, row) }
        end
      end

      def assert_part2_refusal_has_no_clinical_content(ndjson:)
        if ndjson
          refute_includes response.body, "resourceType"
        else
          body = JSON.parse(response.body)
          assert_equal "OperationOutcome", body["resourceType"]
          refute body.key?("entry")
          refute_includes response.body, "Anderson"
        end
      end

      def part2_ndjson_resources(body)
        body.each_line.map(&:strip).reject(&:empty?).map { |line| JSON.parse(line) }
      end

      # Every resource in the response whose meta.security holds a Part 2
      # code: the resource itself, Bundle entries, and contained resources.
      # A Bundle that holds one counts as well, since the Bundle carries the
      # notice for what is inside it.
      def part2_labelled_resources(resource)
        return [] unless fhir_resource_hash?(resource)

        nested = Array(resource["entry"]).filter_map { |entry| entry["resource"] if entry.is_a?(Hash) } +
          Array(resource["contained"])
        inner = nested.flat_map { |child| part2_labelled_resources(child) }
        own = part2_labelled?(resource) || (resource["resourceType"] == "Bundle" && inner.any?)
        (own ? [ resource ] : []) + inner
      end

      def part2_labelled?(resource)
        security = resource.dig("meta", "security")
        Array(security).any? { |coding| coding.is_a?(Hash) && part2_code?(coding["code"]) }
      end

      # The filter's own rule: the code as text, with whitespace (Unicode
      # spaces and zero-width characters included) taken off both ends,
      # compared without regard to case.
      PART2_PADDING = /\A[[:space:]\u200B\u200C\u200D\u2060\uFEFF]+|[[:space:]\u200B\u200C\u200D\u2060\uFEFF]+\z/

      def part2_code?(code)
        value = code.to_s.gsub(PART2_PADDING, "")
        Part2RedisclosureNotice::PART2_CODES.any? { |part2| part2.casecmp?(value) }
      end

      def assert_part2_noticed(resource, row)
        meta = resource["meta"].is_a?(Hash) ? resource["meta"] : {}
        where = "#{row}: #{resource['resourceType']}/#{resource['id']}"
        refrain = Part2RedisclosureNotice::REFRAIN
        notice = {
          "url" => Part2RedisclosureNotice::EXTENSION_URL,
          "valueString" => Part2RedisclosureNotice::TEXT
        }

        assert Array(meta["security"]).any? { |coding| coding.is_a?(Hash) && coding.slice("system", "code") == refrain },
          "#{where} is Part 2-labelled and left without the NORDSCLCD refrain coding"
        assert_includes Array(meta["extension"]), notice,
          "#{where} is Part 2-labelled and left without the 2.32 notice"
      end
    end
  end
end
