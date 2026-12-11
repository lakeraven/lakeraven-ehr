# EHR services

## `Lakeraven::EHR::Result`

Shared outcome for an operation whose caller branches on several expected
failure modes. Reference the class as `Lakeraven::EHR::Result` (Zeitwerk loads
`app/services/lakeraven/ehr/result.rb`). Do not nest another `Result` inside a
service.

```ruby
result = Lakeraven::EHR::Result.success(payload)
result = Lakeraven::EHR::Result.failure(:reason, field: :dfn)

result.success?   # true or false
result.failure?   # the opposite
result.error      # nil on success; a non-empty Symbol on failure
result.payload    # the produced value, or nil
result.extras     # frozen Hash of keyword detail; {} when none
```

`Result.new(success:, payload: nil, error: nil, **extras)` is the keyword
constructor. It raises `ArgumentError` unless `success` is exactly `true` or
`false`, a success carries no error, and a failure's error is a non-empty
Symbol. Instances are frozen. `==`, `eql?`, and `hash` compare success,
payload, error, and extras.

Use a `Result` when the operation has a few named failure modes the caller is
expected to branch on (`:invalid_input`, `:permission_denied`, `:not_found`,
and so on).

Raise for unexpected and infrastructure failures (a gateway timeout, a
programming error, a down RPC). A `Result` never swallows an exception: do
not rescue an error only to return `Result.failure`. Let it propagate.

### Services

Result-style (migrated):

- `EncounterLifecycleService#open` returns `Lakeraven::EHR::Result`. Success
  payload is the hydrated chart (`:encounter`, `:brief_header`, `:vitals`,
  `:problems`, `:allergies`, `:reminders`, `:reminders_status`). Failures are
  `:invalid_input`, `:permission_denied`, and `:not_found`. Gateway exceptions
  still propagate.

Not yet migrated. Shapes below are what the code returns today:

- `VitalsEntryService#save` returns its own nested `Result` struct (`success`,
  `measurements`, `error`, `raw`), not `Lakeraven::EHR::Result`.
- `EligibilityService.check` returns an `EligibilityResult` (checks, `eligible?`,
  fact tree).
- `CpoeService.create_medication_order`, `create_lab_order`, and
  `create_imaging_order` return an `OrderResult` (`order`, `errors`,
  `success?`, plus optional `interaction_result` / `erx_result`).
- `ClinicalReconciliationService#import_from_fhir_bundle` and
  `#import_from_ccda` return an `ImportResult` struct (`success`, `session`,
  `errors`), not a Hash.
- `EhiExportService#export` returns a Hash. Success is
  `{ success: true, files:, patient_dfn:, exported_at: }`. Failure is
  `{ success: false, errors:, files: [] }`. The method rescues `StandardError`
  into that failure Hash.

Raise-style, or a plain return that is not a `Result`:

- `AmendmentService.request` returns the `AmendmentRequest` model. Invalid
  input raises from `AmendmentRequest.create!`.
- `PatientDataService#medications` returns an Array (direct medication rows,
  or parsed PHR rows). Fetch errors are rescued inside the service and become
  an empty Array; the method does not raise for those failures and does not
  return a `Result`.
