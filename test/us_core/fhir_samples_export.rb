# frozen_string_literal: true

require "test_helper"
require_relative "../dummy/lib/lakeraven_demo_seeds"

# Writes the FHIR JSON the engine serves, for the US Core validator.
#
# Not part of `bin/rails test` (the file name does not end in _test.rb).
# Run it on its own, then validate what it wrote:
#
#   US_CORE_SAMPLES_DIR=tmp/us-core-samples bin/rails test test/us_core/fhir_samples_export.rb
#   test/us_core/validate.rb tmp/us-core-samples
#
# Every read and search the CapabilityStatement declares is requested over
# HTTP against the demo seeds, so the samples are what a client receives, not
# what a serializer returns in isolation. Each search match is also written
# on its own, because a profile applies to a resource, not to the Bundle.
class USCoreSamplesExport < ActionDispatch::IntegrationTest
  include SmartAuthTestHelper

  ENGINE = "/lakeraven-ehr"

  # A read by id needs an id the seeds hold.
  READ_IDS = { "Practitioner" => "101", "PractitionerRole" => "101-1", "ValueSet" => "us-core-sample",
               "RelatedPerson" => "1-emergency-contact" }.freeze

  setup do
    setup_smart_auth(scopes: "system/*.read")
    @dir = Pathname(ENV.fetch("US_CORE_SAMPLES_DIR", Rails.root.join("../../tmp/us-core-samples").to_s)).expand_path
    FileUtils.rm_rf(@dir)
    FileUtils.mkdir_p(@dir.join("resources"))

    RpmsStandIn.install! do |m|
      RpmsStandIn::Baseline.call(m)
      LakeravenDemoSeeds.seed(m)
    end
    seed_beyond_the_demo_chart

    @valueset_dir = Dir.mktmpdir
    File.write(File.join(@valueset_dir, "us-core-sample.json"),
               { resourceType: "ValueSet", id: "us-core-sample", status: "active" }.to_json)
    @valueset_paths_were = Lakeraven::EHR::TerminologyService.additional_valueset_paths
    Lakeraven::EHR::TerminologyService.additional_valueset_paths = [ @valueset_dir ]
  end

  teardown do
    teardown_smart_auth
    RpmsStandIn.install_baseline!
    Lakeraven::EHR::TerminologyService.additional_valueset_paths = @valueset_paths_were
    FileUtils.rm_rf(@valueset_dir)
  end

  test "export what every declared read and search serves" do
    get "#{ENGINE}/metadata"
    assert_response :ok
    write("metadata.json", response.body)

    manifest = declared_resources.flat_map { |type, interactions| export(type, interactions) }
    write("manifest.json", JSON.pretty_generate(manifest))

    assert manifest.any? { |sample| sample[:kind] == "resource" }, "no resource was exported"
  end

  private

  def declared_resources
    JSON.parse(File.read(@dir.join("metadata.json"))).dig("rest", 0, "resource").to_h do |resource|
      [ resource["type"], resource["interaction"].map { |i| i["code"] } ]
    end
  end

  def export(type, interactions)
    samples = []
    samples << fetch(type, "read", "#{ENGINE}/#{type}/#{read_id(type)}") if interactions.include?("read")
    samples.concat(search(type)) if interactions.include?("search-type")
    samples.compact
  end

  def read_id(type)
    return @audit_event.id if type == "AuditEvent"
    return READ_IDS.fetch(type) if READ_IDS.key?(type)
    return "1" if %w[Patient Organization Location].include?(type)
    return first_medication_reference_id if type == "Medication"

    first_match_id(type)
  end

  # Medication has no search: its id is the first medicationReference patient 1's
  # MedicationRequest search serves.
  def first_medication_reference_id
    get "#{ENGINE}/MedicationRequest", params: search_params("MedicationRequest"), headers: @headers
    assert_response :ok, "search MedicationRequest: #{response.body}"
    reference = JSON.parse(response.body).fetch("entry").filter_map { |e| e.dig("resource", "medicationReference", "reference") }.first
    assert reference, "no MedicationRequest carries a medicationReference"
    reference.delete_prefix("Medication/")
  end

  # A patient-scoped type's id comes from what its search serves.
  def first_match_id(type)
    get "#{ENGINE}/#{type}", params: search_params(type), headers: @headers
    assert_response :ok, "search #{type}: #{response.body}"
    entries = JSON.parse(response.body).fetch("entry", [])
    match = entries.find { |entry| entry.dig("search", "mode") == "match" }
    flunk "search #{type} returned no match to read: seed one" unless match

    match.dig("resource", "id")
  end

  def fetch(type, interaction, path, params = {})
    get path, params: params, headers: @headers
    assert_response :ok, "#{interaction} #{type}: #{response.body}"

    file = "#{type}-#{interaction}.json"
    write(file, response.body)
    { kind: interaction == "read" ? "resource" : "bundle", type: type, file: file, request: request.fullpath }
  end

  def search(type)
    bundle = fetch(type, "search", "#{ENGINE}/#{type}", search_params(type))
    entries = JSON.parse(File.read(@dir.join(bundle[:file]))).fetch("entry", [])
    matches = entries.select { |entry| entry.dig("search", "mode") == "match" }

    resources = matches.each_with_index.map do |entry, index|
      file = "resources/#{type}-#{index + 1}.json"
      write(file, JSON.pretty_generate(entry["resource"]))
      { kind: "resource", type: type, file: file, request: bundle[:request] }
    end
    [ bundle, *resources ]
  end

  # Patient-compartment searches require the patient; the rest search
  # unfiltered, as a client listing the type would.
  def search_params(type)
    case type
    when "Patient" then { _id: "1" }
    when "Practitioner" then { name: "MARTINEZ" }
    when "PractitionerRole" then { practitioner: "101" }
    when "Location" then { name: "CLINIC" }
    when "AuditEvent" then { patient: "Patient/1" }
    when "Measure", "MeasureReport", "ValueSet" then {}
    else { patient: "1" }
    end
  end

  # The demo chart has no referrals, no audit trail and no lab results: add
  # one of each (a released lab specimen) so ServiceRequest, AuditEvent and
  # Specimen are sampled with content.
  def seed_beyond_the_demo_chart
    RpmsStandIn.answer(RpmsRpc::Practitioner, :roles, 101, with: {
      duz: 101, name: "MARTINEZ,SARAH", provider_class: "PHYSICIAN", service_section: "MEDICINE",
      divisions: [ { ien: 1, name: "Example Health Center" } ], user_classes: []
    })
    RpmsStandIn.answer(RpmsRpc::Referral, :for_patient, 1, with: [
      { ien: "1001", patient_dfn: 1, status: "active", date: Date.new(2026, 1, 15), provider: "MARTINEZ,SARAH" }
    ])
    taken = Time.new(2026, 10, 5, 9, 30)
    RpmsStandIn.answer(RpmsRpc::Vital, :for_patient, 1,
                       with: RpmsStandIn::Baseline::VITALS.map(&:dup) +
                             [ { measurement_ien: 20, type: "O2", value: "97", recorded_date: taken, display: "97" } ])
    RpmsStandIn.answer(RpmsRpc::Measurement, :latest, 1, with: [
      { type: "HC", value: "16.5", units: "in", date: taken, measurement_ien: 430, entered_in_error: false, date_source: :event },
      { type: "BMIP", value: "55", units: "%", date: taken, measurement_ien: 431, entered_in_error: false, date_source: :event },
      { type: "HCP", value: "60", units: "%", date: taken, measurement_ien: 432, entered_in_error: false, date_source: :event },
      { type: "WLP", value: "48", units: "%", date: taken, measurement_ien: 433, entered_in_error: false, date_source: :event }
    ])
    RpmsStandIn.answer(RpmsRpc::PatientGoal, :for_patient, 1, with: [
      { ien: 5, goal_number: 1, setting: "GOAL SET", status: "A", name: "Walk 30 minutes a day",
        start_date: Date.new(2026, 11, 16), types: [], reviews: [] }
    ])
    seed_lab_specimen
    RpmsStandIn.answer(Lakeraven::EHR::PatientProfileGateway, :contacts, 1, with: {
      emergency: { name: "TESTCONTACT,ALEX QUINN", relationship: { ien: 22, name: "SPOUSE" }, other_relationship: "",
                   address_line1: "1 TEST ST", address_line2: "UNIT 2", address_line3: "", city: "TESTVILLE",
                   state: { ien: 48, name: "WASHINGTON" }, zip: "12345", phone: "555-555-0100",
                   phone_work: "555-555-0101" },
      next_of_kin: {}
    })
    @audit_event = Lakeraven::EHR::AuditEvent.create!(event_type: "rest", action: "R", outcome: "0",
                                       entity_type: "Patient", entity_identifier: "1")
  end

  # RpmsRpc::Lab.results answers what was collected in the asked range.
  def seed_lab_specimen
    collected = Time.new(2026, 11, 2, 8, 0)
    row = { area: "CH", collected_at: collected, specimen_ien: 72, specimen: "SERUM", accession: "CH 1201 4",
            provider: "PROVIDER,TEST",
            tests: [ { test_ien: 175, name: "GLUCOSE", value: "90", flag: nil, units: "mg/dL", range: "70-110",
                       loinc: "2345-7" } ],
            text: [], released_at: collected + 6.hours, status: :final }
    RpmsStandIn.answer(RpmsRpc::Lab, :results, 1) do |_dfn, from:, to: Date.today|
      [ row ].select { |r| r[:collected_at].to_date.between?(from.to_date, to.to_date) }.map(&:dup)
    end
  end

  def write(file, body)
    File.write(@dir.join(file), body)
  end
end
