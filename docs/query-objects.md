# Query objects

A query object holds the search logic of one controller action: which rows
match, in what order, and which page of them comes back. It takes the
controller's already-authorized base scope and the search inputs, and returns
data. The controller keeps everything else.

## Where they live

`app/queries/lakeraven/ehr/`, one class per file, in the `Lakeraven::EHR`
namespace (`audit_event_query.rb` defines `Lakeraven::EHR::AuditEventQuery`).
The directory is autoloaded like any other `app/` subdirectory; no
configuration is needed. Unit tests live under `test/queries/lakeraven/ehr/`.

## Rules

- The query takes the controller's already-authorized base scope and only
  narrows it. It never widens tenant, patient or user scope: every row it
  returns is a row of the scope it was given. An empty base scope stays empty
  whatever is asked.
- Authorization stays in the controller: `compartment_bound`, the scoped base
  relation, `before_action` checks, rate limits and disclosure surfaces are not
  moved into a query.
- Parameter validation stays in the controller. The query receives values the
  controller has already accepted, as plain keyword arguments, not `params`.
- The query returns a relation or an array. It does not render, build bundles,
  or know about HTTP.

## Adding one

1. Write a characterization test first, against the endpoint as it is today
   (see `test/integration/audit_event_search_characterization_test.rb`), so the
   move cannot change behaviour unnoticed.
2. Write the unit test under `test/queries/lakeraven/ehr/` describing the
   interface: constructor keywords and what each public method returns.
3. Create the class in `app/queries/lakeraven/ehr/` and move the logic into it
   unchanged in meaning, with the comments that explain it.
4. Make the controller action build the query from its authorized scope and
   its params, and render from the result. Remove only the private methods
   that moved.

## Examples

`AuditEventQuery` backs `GET /AuditEvent`. The controller passes
`scoped_events` (already bound to the token's patient, if any), the
`?patient=` compartment DFN when that parameter is present, the `_sort` keys as
`[name, descending]` pairs, and the paging offset and count. The query narrows
to Patient-typed rows for that DFN, orders by the sort keys with `created_at`
and `id` ascending appended for stable paging, and exposes `relation`,
`order`, `page` (a relation) and `total` (the whole narrowed count).

`PatientSearchQuery` backs `GET /Patient`. The controller passes `_id`,
`identifier`, `name`, `gender` (only when given) and a `birthdate_match`
predicate (its own `date_searches_match?`, only when birthdate is given).
`call` returns the array of matching patients, every given parameter narrowing
the set. Sorting, paging, `_revinclude`, validation and the patient-context
checks remain in `PatientsController`.
