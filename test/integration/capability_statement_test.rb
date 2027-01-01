# frozen_string_literal: true

require "test_helper"

# GET /metadata (#574): the CapabilityStatement, checked against the routes
# and the wire in both directions. A capability it declares must work, and a
# routed type, interaction or search parameter that works must be declared.
# Every declaration is read from the served document, not from the Ruby map
# behind it.
class CapabilityStatementTest < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"
  METADATA = "#{ENGINE}/metadata".freeze

  # Measure/$import is routed but has no standard OperationDefinition to
  # name, so it is not declared.
  UNDECLARED_OPERATIONS = [ %w[Measure import] ].freeze

  # Baseline patients (test_helper): 1 Anderson,Alice F 1980-05-15;
  # 2 MOUSE,MICKEY M 2010-02-14; 3 DOE,JANE F 1990-12-25. Vitals for 1.
  SEARCH_PROBES = {
    %w[Patient _id] => lambda {
      assert_equal %w[2], search_ids("Patient", _id: "2")
      assert_empty search_ids("Patient", _id: "2", gender: "female"), "_id combines with the other parameters"
    },
    %w[Patient name] => lambda {
      ids = search_ids("Patient", name: "Anderson")
      assert_includes ids, "1"
      refute_includes ids, "2"
    },
    %w[Patient birthdate] => lambda {
      assert_equal %w[3], search_ids("Patient", birthdate: "1990-12-25")
      assert_equal %w[3], search_ids("Patient", birthdate: "1990")
      assert_equal %w[3], search_ids("Patient", birthdate: "1990-12")
      assert_equal %w[1 3], search_ids("Patient", birthdate: "lt2000-01-01").sort
      assert_equal %w[2 3], search_ids("Patient", birthdate: "ge1990-12-25").sort
      get "#{ENGINE}/Patient?birthdate=ge1990-12-25&birthdate=lt2000", headers: @headers
      assert_equal %w[3], JSON.parse(response.body)["entry"].map { |e| e.dig("resource", "id") }
      assert_refused("Patient", birthdate: "yesterday")
      assert_refused("Patient", birthdate: "1990-13-01")
      assert_equal %w[3], search_ids("Patient", birthdate: "ap1990")
      assert_refused("Patient", birthdate: "zz1990")
    },
    %w[Patient gender] => lambda {
      assert_equal %w[2], search_ids("Patient", gender: "male")
      assert_equal %w[1 3], search_ids("Patient", gender: "female").sort
      assert_empty search_ids("Patient", gender: "other")
      assert_refused("Patient", gender: "M")
    },
    %w[Practitioner name] => lambda {
      ids = search_ids("Practitioner", name: "CHEN")
      assert_includes ids, "102"
      refute_includes ids, "101"
    },
    %w[PractitionerRole practitioner] => lambda {
      assert_equal %w[101-1 101-2], search_ids("PractitionerRole", practitioner: "Practitioner/101")
      assert_equal %w[101-1 101-2], search_ids("PractitionerRole", practitioner: "101")
      assert_empty search_ids("PractitionerRole", practitioner: "102")
      assert_refused("PractitionerRole", {})
      assert_refused("PractitionerRole", practitioner: "abc")
    },
    %w[Observation category] => lambda {
      refute_empty search_ids("Observation", patient: "1", category: "vital-signs")
      assert_empty search_ids("Observation", patient: "1", category: "laboratory")
      refute_empty search_ids("Observation", patient: "1",
                              category: "http://terminology.hl7.org/CodeSystem/observation-category|vital-signs")
      assert_empty search_ids("Observation", patient: "1", category: "http://example.org/other|vital-signs")
    },
    %w[Observation code] => lambda {
      codes = search_resources("Observation", patient: "1", code: "8867-4,8310-5")
              .map { |r| r.dig("code", "coding", 0, "code") }
      assert_equal %w[8310-5 8867-4], codes.sort
      assert_equal %w[8867-4], search_resources("Observation", patient: "1", code: "http://loinc.org|8867-4")
        .map { |r| r.dig("code", "coding", 0, "code") }
      assert_empty search_ids("Observation", patient: "1", code: "http://snomed.info/sct|8867-4")
    },
    %w[Observation date] => lambda {
      refute_empty search_ids("Observation", patient: "1", date: "2026-09")
      refute_empty search_ids("Observation", patient: "1", date: "ge2026-01-01")
      assert_empty search_ids("Observation", patient: "1", date: "lt2026-01-01")
      assert_refused("Observation", patient: "1", date: "soon")
    },
    %w[Procedure date] => lambda {
      RpmsStandIn.answer(RpmsRpc::Procedure, :for_patient, 1,
        with: [ { ien: "7001", name: "Office visit", date: Date.new(2026, 3, 10), provider: "MARTINEZ,SARAH" } ])
      assert_equal %w[1-7001], search_ids("Procedure", patient: "1", date: "2026-03")
      assert_equal %w[1-7001], search_ids("Procedure", patient: "1", date: "le2026-03-10")
      assert_empty search_ids("Procedure", patient: "1", date: "gt2026-03-31")
    },
    %w[Encounter date] => lambda {
      RpmsStandIn.answer(RpmsRpc::Encounter, :visits, 1,
        with: [ { location: "Clinic", category: "AMBULATORY", datetime: Time.new(2026, 3, 10, 9, 0, 0),
                  visit_ien: 11, location_ien: 1, service_category: "A" } ])
      refute_empty search_ids("Encounter", patient: "1", date: "ge2026-03-10")
      assert_empty search_ids("Encounter", patient: "1", date: "lt2026-03-01")
    },
    %w[Immunization date] => lambda {
      RpmsStandIn.answer(RpmsRpc::Immunization, :for_patient, 1,
        with: [ { ien: "1", vaccine_display: "COVID-19 Vaccine", occurrence_datetime: Time.new(2026, 1, 15, 9, 0, 0) } ])
      refute_empty search_ids("Immunization", patient: "1", date: "2026")
      assert_empty search_ids("Immunization", patient: "1", date: "2025")
    },
    %w[ServiceRequest authored] => lambda {
      RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "41", date: Date.new(2026, 3, 10), status: "A" } ])
      refute_empty search_ids("ServiceRequest", patient: "1", authored: "2026-03-10")
      assert_empty search_ids("ServiceRequest", patient: "1", authored: "eb2026-01-01")
    },
    %w[AuditEvent patient] => lambda {
      mine = Lakeraven::EHR::AuditEvent.create!(event_type: "rest", action: "R", outcome: "0",
                                                entity_type: "Patient", entity_identifier: "1")
      theirs = Lakeraven::EHR::AuditEvent.create!(event_type: "rest", action: "R", outcome: "0",
                                                  entity_type: "Patient", entity_identifier: "2")
      ids = search_ids("AuditEvent", patient: "Patient/1", _count: "100")
      assert_includes ids, mine.id.to_s
      refute_includes ids, theirs.id.to_s
    },
    %w[MedicationRequest status] => lambda {
      RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1, with: [
        { order_id: "1R;O", type: "OP", name: "LISINOPRIL 10MG TAB", status: "ACTIVE", stop_date: Date.new(2027, 12, 31),
          instructions: [], comments: [] },
        { order_id: "2R;O", type: "OP", name: "METFORMIN 500MG TAB", status: "DISCONTINUED", stop_date: Date.new(2027, 12, 31),
          instructions: [], comments: [] }
      ])
      assert_equal %w[1-1R-O], search_ids("MedicationRequest", patient: "1", status: "active")
      assert_equal %w[1-2R-O], search_ids("MedicationRequest", patient: "1", status: "stopped")
      assert_equal %w[1-1R-O], search_ids("MedicationRequest", patient: "1",
                                        status: "http://hl7.org/fhir/CodeSystem/medicationrequest-status|active")
      assert_refused("MedicationRequest", patient: "1", status: "")
    },
    # US Core 6.1.0's mandatory MedicationRequest search is patient + intent
    # (Inferno (g)(10), single patient API).
    %w[MedicationRequest intent] => lambda {
      RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1, with: [
        { order_id: "1R;O", type: "OP", name: "LISINOPRIL 10MG TAB", status: "ACTIVE", stop_date: Date.new(2027, 12, 31),
          instructions: [], comments: [] }
      ])
      assert_equal %w[1-1R-O], search_ids("MedicationRequest", patient: "1", intent: "order")
      assert_equal %w[1-1R-O], search_ids("MedicationRequest", patient: "1", intent: "plan,order")
      assert_equal %w[1-1R-O], search_ids("MedicationRequest", patient: "1",
                                        intent: "http://hl7.org/fhir/CodeSystem/medicationrequest-intent|order")
      assert_empty search_ids("MedicationRequest", patient: "1", intent: "plan")
      assert_empty search_ids("MedicationRequest", patient: "1", intent: "http://example.org/other|order")
      assert_refused("MedicationRequest", patient: "1", intent: "")
    },
    %w[Location name] => lambda {
      with_stub(Lakeraven::EHR::LocationGateway, :search, [ { ien: 1, name: "CLINIC" } ]) do
        assert_equal %w[1], search_ids("Location", name: "cli")
      end
      assert_refused("Location", name: "")
    },
    %w[Encounter _id] => lambda {
      RpmsStandIn.answer(RpmsRpc::Encounter, :visits, 1, with: [
        { location: "Clinic", category: "AMBULATORY", visit_ien: 11, location_ien: 1, service_category: "A" },
        { location: "Clinic", category: "AMBULATORY", visit_ien: 12, location_ien: 1, service_category: "A" }
      ])
      assert_equal %w[1-11], search_ids("Encounter", _id: "1-11")
      assert_equal %w[1-12], search_ids("Encounter", _id: "1-12", patient: "1")
      assert_empty search_ids("Encounter", _id: "3-11")
      assert_empty search_ids("Encounter", _id: "not-an-id")
    },
    %w[ServiceRequest _id] => lambda {
      RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "11", status: "A", purpose: "Cardiology" } ])
      assert_equal %w[1-11], search_ids("ServiceRequest", _id: "1-11")
      assert_empty search_ids("ServiceRequest", _id: "1-12")
    },
    %w[Specimen _id] => lambda {
      PATIENT_SEEDS.fetch("Specimen").call
      id = search_ids("Specimen", patient: "1").first
      assert_equal [ id ], search_ids("Specimen", _id: id)
      assert_empty search_ids("Specimen", _id: "1-no-such-record")
    },
    %w[ServiceRequest category] => lambda {
      RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "11", status: "A", purpose: "Cardiology" } ])
      assert_equal %w[1-11], search_ids("ServiceRequest", patient: "1", category: "http://snomed.info/sct|3457005")
      assert_empty search_ids("ServiceRequest", patient: "1", category: "108252007")
    },
    %w[ServiceRequest code] => lambda {
      RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "11", status: "A", purpose: "Cardiology" } ])
      assert_equal %w[1-11], search_ids("ServiceRequest", patient: "1", code: "3457005")
      assert_empty search_ids("ServiceRequest", patient: "1", code: "http://example.org/other|3457005")
    },
    %w[Condition category] => lambda {
      RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [
        { ien: "11", status: "A", icd_code: "E11.9", description: "Type 2 diabetes", inactive_icd: false }
      ])
      assert_equal %w[1-11], search_ids("Condition", patient: "1", category: "problem-list-item")
      assert_equal %w[1-11], search_ids("Condition", patient: "1",
                                      category: "http://terminology.hl7.org/CodeSystem/condition-category|problem-list-item")
      assert_empty search_ids("Condition", patient: "1", category: "encounter-diagnosis")
      assert_empty search_ids("Condition", patient: "1", category: "|problem-list-item")
    },
    %w[Condition clinical-status] => lambda {
      RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [
        { ien: "11", status: "A", icd_code: "E11.9", description: "Type 2 diabetes", inactive_icd: false },
        { ien: "12", status: "I", icd_code: "J45.909", description: "Asthma", inactive_icd: false }
      ])
      assert_equal %w[1-11], search_ids("Condition", patient: "1", "clinical-status": "active")
      assert_equal %w[1-12], search_ids("Condition", patient: "1",
                                      "clinical-status": "http://terminology.hl7.org/CodeSystem/condition-clinical|inactive")
      assert_equal %w[1-11 1-12], search_ids("Condition", patient: "1", "clinical-status": "active,inactive").sort
      assert_empty search_ids("Condition", patient: "1", "clinical-status": "resolved")
      assert_equal %w[1-11], search_ids("Condition", patient: "1", category: "problem-list-item", "clinical-status": "active")
    },
    %w[AllergyIntolerance clinical-status] => lambda {
      RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, 1, with: { assessed: true, nka: false, allergies: [
        { ien: "11", allergen: "Penicillin", severity: "moderate", signs: "Hives", altered: false }
      ] })
      assert_equal 1, search_resources("AllergyIntolerance", patient: "1", "clinical-status": "active").length
      assert_equal 1, search_resources("AllergyIntolerance", patient: "1",
                                       "clinical-status": "http://terminology.hl7.org/CodeSystem/allergyintolerance-clinical|active").length
      assert_empty search_resources("AllergyIntolerance", patient: "1", "clinical-status": "resolved")
      assert_refused("AllergyIntolerance", patient: "1", "clinical-status": ",")
    }
  }.freeze

  # The patient compartment parameter: required, and it selects the patient.
  # Where a test here gives patient 1 a row, patient 3 must not see it. Each
  # is what the rpms-rpc read the type's gateway makes returns for patient 1.
  PATIENT_SEEDS = {
    "AllergyIntolerance" => -> {
      RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, 1, with: { assessed: true, nka: false, allergies: [
        { ien: "11", allergen: "Penicillin", severity: "moderate", signs: "Hives", altered: false }
      ] })
    },
    "Condition" => -> {
      RpmsStandIn.answer(RpmsRpc::Problem, :for_patient, 1, with: [
        { ien: "11", status: "A", icd_code: "E11.9", description: "Type 2 diabetes", inactive_icd: false }
      ])
    },
    "MedicationRequest" => -> {
      RpmsStandIn.answer(RpmsRpc::Medication, :active_for_patient, 1, with: [
        { order_id: "11R;O", type: "OP", name: "METFORMIN 500MG TAB", status: "ACTIVE", stop_date: Date.new(2027, 12, 31),
          instructions: [], comments: [] }
      ])
    },
    "Goal" => -> {
      RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, 1,
        with: [ { ien: 5, setting: "GOAL SET", status: "A", name: "Walk 30 minutes a day" } ])
    },
    "Procedure" => -> {
      RpmsStandIn.answer(RpmsRpc::Procedure, :for_patient, 1,
        with: [ { ien: "7001", name: "Office visit", date: Date.new(2026, 3, 10), provider: "MARTINEZ,SARAH" } ])
    },
    # RpmsRpc::Lab.results as LabGateway.released_results reads it (#1024).
    "Specimen" => -> {
      RpmsStandIn.answer(RpmsRpc::Lab, :results, 1, with: [
        { area: "CH", collected_at: Time.new(2026, 11, 2, 8, 0), specimen_ien: 72, specimen: "BLOOD", accession: "CH 1201 4",
          provider: "PROVIDER,TEST", tests: [], text: [], released_at: Time.new(2026, 11, 2, 14, 0), status: :final }
      ])
    }
  }.freeze

  PRACTITIONER_ROLES = { duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: "MEDICINE",
                         divisions: [ { ien: 1, name: "Example Health Center" }, { ien: 2, name: "Sample Valley Clinic" } ],
                         user_classes: [] }.freeze

  READ_SEEDS = PATIENT_SEEDS.merge(
    "AllergyIntolerance" => -> {
      RpmsStandIn.answer(RpmsRpc::Allergy, :assessment, 1, with: { assessed: true, nka: false, allergies: [
        { ien: "11", allergen: "Penicillin", severity: nil, signs: nil, altered: false }
      ] })
    },
    "ServiceRequest" => -> {
      RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [ { ien: "11", status: "A", purpose: "Cardiology" } ])
    },
    "Immunization" => -> {
      RpmsStandIn.answer(RpmsRpc::Immunization, :for_patient, 1, with: [ { ien: "11", vaccine_display: "Influenza" } ])
    },
    "Encounter" => -> {
      RpmsStandIn.answer(RpmsRpc::Encounter, :visits, 1,
        with: [ { location: "Clinic", category: "AMBULATORY", visit_ien: 11, location_ien: 1, service_category: "A" } ])
    },
    "RelatedPerson" => -> {
      RpmsStandIn.answer(Lakeraven::EHR::PatientProfileGateway, :contacts, 1,
        with: { emergency: { name: "TESTCONTACT,ALEX" }, next_of_kin: {} })
    }
  ).freeze

  setup do
    setup_smart_auth(scopes: "system/*.*")
    RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: PRACTITIONER_ROLES)
    RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 102, with: nil)
    # The engine ships no ValueSets: a host contributes them as JSON files.
    @valueset_dir = Dir.mktmpdir
    File.write(File.join(@valueset_dir, "capability-probe.json"),
               { resourceType: "ValueSet", id: "capability-probe", name: "CapabilityProbe", status: "active" }.to_json)
    @valueset_paths_were = Lakeraven::EHR::TerminologyService.additional_valueset_paths
    Lakeraven::EHR::TerminologyService.additional_valueset_paths = [ @valueset_dir ]
  end

  teardown do
    teardown_smart_auth
    Lakeraven::EHR::TerminologyService.additional_valueset_paths = @valueset_paths_were
    FileUtils.rm_rf(@valueset_dir)
    Lakeraven::EHR.configuration.token_endpoint_url = nil
  end

  test "metadata is a FHIR R4 CapabilityStatement, served without a token" do
    get METADATA

    assert_response :ok
    assert_equal "application/fhir+json", response.media_type
    assert_equal "CapabilityStatement", statement["resourceType"]
    assert_equal "4.0.1", statement["fhirVersion"]
    assert_equal "instance", statement["kind"]
    assert_equal "active", statement["status"]
    assert_equal Date.current.iso8601, statement["date"]
    assert_includes statement["format"], "json"
    assert_equal "server", rest["mode"]
    assert_equal "http://www.example.com#{ENGINE}", statement.dig("implementation", "url")
  end

  test "the in-process stand-in backend is disclosed as synthetic data" do
    get METADATA

    assert_includes statement.dig("implementation", "description"), "synthetic"
  end

  test "every routed FHIR type is declared, and every declared type is routed" do
    get METADATA

    assert_equal routed.keys.sort, declared_resources.keys.sort
  end

  test "Goal is declared with read, search-type, patient and the US Core profile" do
    get METADATA

    goal = declared_resources.fetch("Goal")
    assert_equal %w[read search-type], goal["interaction"].map { |i| i["code"] }.sort
    assert_includes goal["searchParam"].map { |param| param["name"] }, "patient"
    assert_equal [ "http://hl7.org/fhir/us/core/StructureDefinition/us-core-goal" ], goal["supportedProfile"]
  end

  test "the declared interactions are the routed ones" do
    get METADATA

    routed.each do |type, routes|
      expected = []
      expected << "read" if routes.include?(:show)
      expected << "search-type" if routes.include?(:index)
      expected << "create" if routes.include?(:create)
      declared = declared_resources.fetch(type).fetch("interaction").map { |i| i["code"] }

      assert_equal expected.sort, declared.sort, "#{type} interactions"
    end
  end

  test "no engine route under a FHIR type has a shape this file cannot classify" do
    offenders = Lakeraven::EHR::Engine.routes.routes.filter_map do |route|
      segments = route.path.spec.to_s.delete_suffix("(.:format)").split("/").reject(&:empty?)
      next unless segments.first&.match?(/\A[A-Z]/)
      next unless route_kind(route.verb, segments.drop(1)).nil?

      "#{route.verb} #{route.path.spec.to_s.delete_suffix('(.:format)')}"
    end

    assert_empty offenders, "FHIR routes the capability check cannot classify: #{offenders.join(', ')}"
  end

  test "Medication is declared with the read interaction only, and the US Core profile" do
    get METADATA

    medication = declared_resources["Medication"]
    assert medication, "Medication must be declared"
    assert_equal %w[read], medication["interaction"].map { |i| i["code"] }
    assert_includes Array(medication["supportedProfile"]),
                    "http://hl7.org/fhir/us/core/StructureDefinition/us-core-medication"
    assert_includes Lakeraven::EHR::FHIR::CapabilityStatement::US_CORE_PROFILES.fetch("Medication").then { |v| Array(v) },
                    "http://hl7.org/fhir/us/core/StructureDefinition/us-core-medication"
    refute medication.key?("searchParam"), "Medication has no search, so no search parameters"
    assert Lakeraven::EHR::FHIR::CapabilityStatement::SOURCES["Medication"].present?, "Medication needs a SOURCES entry"
    assert medication["documentation"].present?, "Medication states where its data comes from"
  end

  test "the declared operations are the routed ones" do
    get METADATA

    routed_ops = routed.flat_map { |type, routes| routes.grep(Array).map { |(_, op)| [ type, op ] } }
    declared_ops = declared_resources.flat_map do |type, resource|
      Array(resource["operation"]).map { |op| [ type, op["name"] ] }
    end

    assert_equal (routed_ops - UNDECLARED_OPERATIONS).sort, declared_ops.sort
  end

  test "every declared read, search and create answers on the wire" do
    get METADATA
    resources = declared_resources

    resources.each do |type, resource|
      codes = resource["interaction"].map { |i| i["code"] }
      assert_read_works(type) if codes.include?("read")
      assert_search_works(type, resource) if codes.include?("search-type")
      assert_create_answers(type) if codes.include?("create")
    end
  end

  test "every declared search parameter has a probe here, and every probe is declared" do
    get METADATA

    declared = declared_resources.flat_map do |type, resource|
      Array(resource["searchParam"]).map { |param| [ type, param["name"] ] }.reject { |(_, name)| name == "_sort" }
    end
    probed = SEARCH_PROBES.keys + patient_compartment_types.map { |type| [ type, "patient" ] }

    assert_equal probed.sort, declared.sort
  end

  test "every declared search parameter is applied" do
    SEARCH_PROBES.each_value { |probe| instance_exec(&probe) }
  end

  test "the patient parameter is required and selects the patient" do
    PATIENT_SEEDS.each_value(&:call)

    patient_compartment_types.each do |type|
      get "#{ENGINE}/#{type}", headers: @headers
      assert_response :bad_request, "#{type} without patient"

      search_ids(type, patient: "1")
      next unless PATIENT_SEEDS.key?(type)

      refute_empty search_resources(type, patient: "1"), "#{type}?patient=1"
      assert_empty search_resources(type, patient: "3"), "#{type}?patient=3"
    end
  end

  test "every declared _sort, _include and _revinclude is accepted, and others are refused" do
    get METADATA

    declared_resources.each do |type, resource|
      next unless resource["interaction"].any? { |i| i["code"] == "search-type" }

      base = search_params_for(type, resource)
      sort_names(resource).each { |name| search_ids(type, base.merge(_sort: "-#{name}")) }
      Array(resource["searchInclude"]).each { |value| search_ids(type, base.merge(_include: value)) }
      Array(resource["searchRevInclude"]).each { |value| search_ids(type, base.merge(_revinclude: value)) }

      assert_refused(type, base.merge(_sort: "undeclared"))
      assert_refused(type, base.merge(_include: "#{type}:undeclared"))
      assert_refused(type, base.merge(_revinclude: "Provenance:undeclared"))
    end
  end

  test "the parameters common to every search are declared at rest level" do
    get METADATA

    assert_equal %w[_count _offset _sort _include _elements], rest["searchParam"].map { |param| param["name"] }
  end

  test "the token endpoint is the one smart-configuration publishes, under the engine mount" do
    token = metadata_token_endpoint

    get "#{ENGINE}/.well-known/smart-configuration"
    assert_equal JSON.parse(response.body)["token_endpoint"], token
    assert_equal "http://www.example.com#{ENGINE}/oauth/token", token

    route = Rails.application.routes.recognize_path(URI(token).path, method: :post)
    assert_equal "lakeraven/ehr/backend_services", route[:controller]
    assert_equal "token", route[:action]
  end

  test "a configured token endpoint URL is the one every document publishes" do
    configured = "https://ehr.example.test/lakeraven-ehr/oauth/token"
    Lakeraven::EHR.configuration.token_endpoint_url = configured

    get "#{ENGINE}/.well-known/smart-configuration"
    assert_equal configured, JSON.parse(response.body)["token_endpoint"]
    assert_equal configured, metadata_token_endpoint
  end

  test "the security element names the SMART service and no scopes" do
    get METADATA
    security = rest.fetch("security")

    assert_equal "SMART-on-FHIR", security.dig("service", 0, "coding", 0, "code")
    refute_match %r{(?:patient|user|system)/}, security.to_json
  end

  private

  def statement
    JSON.parse(response.body)
  end

  def rest
    statement.fetch("rest").first
  end

  def declared_resources
    rest.fetch("resource").to_h { |resource| [ resource["type"], resource ] }
  end

  # { "Patient" => [:index, :show, :create], "ValueSet" => [..., [:op, "expand"]] }
  # from the engine's routes: every path whose first segment is a FHIR type.
  def routed
    Lakeraven::EHR::Engine.routes.routes.each_with_object(Hash.new { |h, k| h[k] = [] }) do |route, types|
      segments = route.path.spec.to_s.delete_suffix("(.:format)").split("/").reject(&:empty?)
      type = segments.first
      next unless type&.match?(/\A[A-Z][A-Za-z]+\z/)

      types[type] << route_kind(route.verb, segments.drop(1))
    end
  end

  def route_kind(verb, rest)
    operation = rest.find { |segment| segment.start_with?("$") }
    return [ :op, operation.delete_prefix("$") ] if operation
    return :show if verb == "GET" && rest.length == 1
    return :index if verb == "GET" && rest.empty?

    :create if verb == "POST" && rest.empty?
  end

  def patient_compartment_types
    %w[AllergyIntolerance Condition MedicationRequest Observation Encounter ServiceRequest Immunization
       Procedure Goal Specimen]
  end

  def search_params_for(type, resource)
    required = Array(resource["searchParam"]).any? do |param|
      param["name"] == "patient" && param["documentation"].start_with?("Required")
    end
    return { practitioner: "101" } if type == "PractitionerRole"

    required ? { patient: "1" } : {}
  end

  def sort_names(resource)
    sort = Array(resource["searchParam"]).find { |param| param["name"] == "_sort" }
    return [] unless sort

    sort["documentation"][/Sorts on: (.*?)\. /, 1].split(", ")
  end

  def search_resources(type, params)
    get "#{ENGINE}/#{type}", params: params, headers: @headers
    assert_response :ok, "#{type}?#{params.to_query}: #{response.body}"
    bundle = JSON.parse(response.body)
    assert_equal "searchset", bundle["type"]
    bundle.fetch("entry", []).select { |e| e.dig("search", "mode") == "match" }.map { |e| e["resource"] }
  end

  def search_ids(type, params)
    search_resources(type, params).map { |resource| resource["id"].to_s }
  end

  def assert_refused(type, params)
    get "#{ENGINE}/#{type}", params: params, headers: @headers

    assert_response :bad_request, "#{type}?#{params.to_query}"
    assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
  end

  def assert_read_works(type)
    get "#{ENGINE}/#{type}/#{read_probe_id(type)}", headers: @headers

    assert_response :ok, "#{type} read: #{response.body}"
    assert_equal type, JSON.parse(response.body)["resourceType"]
  end

  def read_probe_id(type)
    case type
    when "Practitioner" then "101"
    when "PractitionerRole" then "101-1"
    when "AuditEvent"
      Lakeraven::EHR::AuditEvent.create!(event_type: "rest", action: "R", outcome: "0",
                                         entity_type: "Patient", entity_identifier: "1").id
    when "ValueSet" then "capability-probe"
    when "Patient", "Organization", "Location" then "1"
    when "Medication" then medication_read_probe_id
    else patient_scoped_read_probe_id(type)
    end
  end

  # Medication has no search: the id a read takes is the one a MedicationRequest
  # references (#1023).
  def medication_read_probe_id
    READ_SEEDS["MedicationRequest"].call
    RpmsStandIn.answer(RpmsRpc::Medication, :profile, 1, with: [
      { order_id: "11R;O", type: "OP", name: "METFORMIN 500MG TAB", status: "ACTIVE", rxnorm: "861007",
        instructions: [], comments: [] }
    ])
    search_resources("MedicationRequest", patient: "1")
      .filter_map { |r| r.dig("medicationReference", "reference") }.first.to_s.delete_prefix("Medication/")
  end

  # A search hands back the id a read takes (FHIR::PatientScopedId).
  def patient_scoped_read_probe_id(type)
    READ_SEEDS[type]&.call
    return "1-emergency-contact" if type == "RelatedPerson" # read by id only, no search

    search_ids(type, patient: "1").first
  end

  def assert_search_works(type, resource)
    search_resources(type, type == "Location" ? { name: "CLINIC" } : search_params_for(type, resource))
  end

  # Reaching the handler is what the route table cannot show: an empty body
  # is refused by the action itself, not by routing.
  def assert_create_answers(type)
    post "#{ENGINE}/#{type}", params: "{}", headers: @headers.merge("Content-Type" => "application/fhir+json")

    assert_includes [ 400, 422 ], response.status, "#{type} create: #{response.body}"
    assert_equal "OperationOutcome", JSON.parse(response.body)["resourceType"]
  end

  def metadata_token_endpoint
    get METADATA
    oauth = rest.dig("security", "extension").find do |extension|
      extension["url"] == "http://fhir-registry.smarthealthit.org/StructureDefinition/oauth-uris"
    end
    oauth.fetch("extension").find { |extension| extension["url"] == "token" }.fetch("valueUri")
  end
end
