# FHIR API

lakeraven-ehr serves a FHIR R4 API over RPMS, and each deployment publishes its own endpoints.
This page tells an app developer how to find them, how to get an app registered, what each scope grants, and what works today.

## What a deployment has open

The engine has three disclosure surfaces, and each is closed until the deployment's operator opens it by name: `fhir_api`, `bulk_export` and `ccda`.
A closed surface answers a bare 404, before any authentication, so a 404 on every route below can mean the surface is closed rather than that the record is missing.

| Surface | What it gates |
|---|---|
| `fhir_api` | The FHIR resource routes, `Measure/$import`, SMART App Launch (`/smart/launch`, `/oauth/authorize` and the `authorization_code` grant at `/oauth/token`), and any `Authorization: Bearer` request to the API |
| `bulk_export` | `/exports` and its files, including with a bearer token |
| `ccda` | The C-CDA routes, which this page does not cover |

These stay open on every deployment: `/metadata`, `/.well-known/smart-configuration`, `/smart/style`, and the Backend Services (`client_credentials`) grant at `/oauth/token`.

## Discovery and base URLs

Every path below sits under the deployment's mount, which the sample host app sets to `/lakeraven-ehr`.
The service base URL is `https://<deployment host>/lakeraven-ehr`; when the deployment configures its token endpoint URL, the base URL is that URL without `/oauth/token`.
A launch's `aud` must name this base URL exactly (a trailing slash is ignored).

Read these two documents first. Neither needs a token, and both are built from the running version's code and backend capabilities:

- `<base>/metadata`: the CapabilityStatement, with every resource type, interaction, search parameter (by name, per type) and operation served, and the authorize and token URLs in `rest.security`.
- `<base>/.well-known/smart-configuration`: the authorize and token endpoints, grant types, client authentication methods and signing algorithms, `scopes_supported`, PKCE methods and SMART capabilities.

Neither document follows the disclosure surfaces: with `fhir_api` closed they still list the resource types, the authorize endpoint and the launch capabilities, all of which then answer 404.

`scopes_supported` lists the Backend Services (`system/`) scopes only.
It is optional in SMART, and the scopes a launched app can get depend on the signed-in user's own RPMS access, so no fixed list of `patient/` or `user/` scopes would be true for everyone.
Both documents follow the deployment's backend: a type whose backend capability is missing (see [Resource types](#resource-types-and-interactions)) drops out of `/metadata` and out of `scopes_supported` together.

The list of every deployment's service base URL is described in [Service base URLs](#service-base-urls).

## Endpoints

| Path | What it gives you | Sign-in | Surface |
|---|---|---|---|
| `/metadata` | The CapabilityStatement | None | Always open |
| `/.well-known/smart-configuration` | The SMART configuration | None | Always open |
| `/smart/style` | The style a launched token's `smart_style_url` names | None | Always open |
| `/oauth/authorize` | SMART App Launch authorization, GET or POST | The user's own RPMS sign-on | `fhir_api` |
| `/oauth/token` | Tokens: `authorization_code` for a launched app, `client_credentials` for Backend Services | Client authentication | `fhir_api` for `authorization_code`; `client_credentials` always open |
| `/smart/launch` | EHR launch: a signed-in user opens a patient in a registered app | The user's browser session | `fhir_api` |
| `/<Type>`, `/<Type>/<id>` | The FHIR resources below | Bearer token | `fhir_api` |
| `/exports` | A single-patient EHI export, not FHIR Bulk Data (see [Exports](#exports)) | Bearer token | `bulk_export` |

There is no revocation, introspection, registration, OpenID Connect userinfo or JWKS endpoint.

## Register an app

The deployment's operator registers each app.
There is no self-service registration and no registration endpoint: the operator creates the client record on the deployment's host.

### Single-patient apps (SMART App Launch)

Send the operator:

- the app's name;
- every redirect URI (each is matched exactly), and its launch URI if it supports EHR launch;
- how it authenticates: public, confidential with a client secret, or confidential with a key set;
- for a key-based client, an HTTPS `jwks_uri` on a publicly routable host;
- the scopes it needs, for example `launch launch/patient patient/*.rs` for a single-patient app (see [Scopes](#patient-user-and-launch-scopes) before adding `user/` scopes).

Outside development, Doorkeeper refuses an `http:` redirect URI unless the deployment's Doorkeeper configuration turns that check off, so use `https:`.

The operator records a client with those redirect URIs, launch URI, scopes, whether it is confidential, and its `jwks_uri` or a client secret.
You get back a `client_id`, and the `client_secret` if you chose one.

| Client type | How it authenticates at `/oauth/token` |
|---|---|
| Public | `client_id` and PKCE alone; sending a secret is refused |
| Confidential symmetric | `client_secret`, by HTTP Basic or in the request body (Basic wins when both are sent) |
| Confidential asymmetric | A client assertion signed with RS384 or ES384 (see [Client assertions](#client-assertions)) |

### Multi-patient apps (Backend Services)

Send the operator:

- the app's name;
- an HTTPS `jwks_uri` on a publicly routable host, publishing an RSA key for RS384;
- the `system/` scopes it needs, from `scopes_supported`.

The operator records a confidential client with that `jwks_uri`, the out-of-band redirect URI (`urn:ietf:wg:oauth:2.0:oob`, which marks it as not a launch client), its `system/` scopes, and the organization it is bound to.
You get back a `client_id`.

The token endpoint refuses a client with no organization recorded, and refuses every Backend Services client once two clients are recorded for different organizations.
The organization is recorded but is not yet applied to reads.

The server honours your JWKS `Cache-Control`, up to five minutes, so a rotated key takes effect within that time.

### Client assertions

Backend Services clients and confidential asymmetric launch clients authenticate the same way: send `client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer` and `client_assertion`, a JWT with:

- header `alg`: `RS384` for Backend Services; `RS384` or `ES384` for a launch client;
- header `kid`: the `kid` of a key in your JWKS. An assertion without a `kid`, or with one your JWKS does not publish, is refused;
- `iss` and `sub`: both your `client_id`;
- `aud`: the token endpoint URL that smart-configuration publishes;
- `exp`: no more than five minutes ahead (and, if you send `iat`, no more than five minutes after it);
- `jti`: a value this client has not used before.

A launch client may also send `client_id`; if it does, it must match `iss`.

## Scopes

Scopes use the SMART v2 form `<context>/<Type or *>.<permissions>`, with permissions from `c` (create), `r` (read by id), `u`, `d` and `s` (search), in that order.
Tokens always carry v2.

v1 scopes are accepted, in a request and in a registration, and are translated: `.read` becomes `.rs`, `.write` becomes `.cud`, and `.*` becomes `.cruds`.
A scope the server cannot read grants nothing and is dropped, including granular v2 scopes with a query (`patient/Observation.rs?category=...`), `openid`, `fhirUser` and `offline_access`.
The `scope` in the token response is what you actually got.

### `patient/`, `user/` and launch scopes

These are for SMART App Launch only.

- `patient/<Type>.<p>` reads one patient's record. `patient/` scopes are granted only when the launch has a patient.
- `user/<Type>.<p>` reads whatever the signed-in user may read in RPMS, any patient, but only in a token with no `patient/` scope.
- Any `patient/` scope binds the whole token to its patient. Every patient-compartment read or search through that token, under its `user/` scopes too, must name that patient: one naming another patient, or a search naming none, is refused with 403. Asking for `patient/` and `user/` scopes together therefore still reads one patient; an app that needs other patients asks for `user/` scopes only.
- `launch` is granted for an EHR launch that sent `launch` and asked for this scope.
- `launch/patient` asks for a patient on a standalone launch: the user picks one after signing in, if they can search patients. It is granted when the launch has a patient.

What a launched app gets is what it asked for, within its registration, within the signed-in user's own RPMS access.
The user's access comes from their RPMS options and security keys at sign-on; a wildcard request is granted as the user's own per-type scopes, never as a wildcard.
If nothing clinical can be granted, the app gets `invalid_scope`.
The "Launched app" column in [Resource types](#resource-types-and-interactions) says which types a user's access can include at all.

### `system/` scopes (Backend Services)

These are the scopes `scopes_supported` advertises when the backend provides every capability.

| Scope | Grants |
|---|---|
| `system/*.rs` | Read by id and search of every resource type |
| `system/Patient.rs` | Read and search `Patient` |
| `system/Practitioner.rs` | Read and search `Practitioner` |
| `system/PractitionerRole.rs` | Read and search `PractitionerRole` |
| `system/Organization.r` | Read `Organization` by id |
| `system/Location.rs` | Read and search `Location` |
| `system/AllergyIntolerance.rs` | Read and search `AllergyIntolerance` |
| `system/Condition.rs` | Read and search `Condition` |
| `system/MedicationRequest.rs` | Read and search `MedicationRequest` |
| `system/Medication.r` | Read `Medication` by id |
| `system/Observation.rs` | Read and search `Observation` |
| `system/Encounter.rs` | Read and search `Encounter` |
| `system/ServiceRequest.rs` | Read and search `ServiceRequest` (backend capability `prc_referrals`) |
| `system/Immunization.rs` | Read and search `Immunization` (backend capability `ihs_immunization`) |
| `system/Procedure.rs` | Read and search `Procedure` |
| `system/Goal.rs` | Read and search `Goal` |
| `system/Specimen.rs` | Read and search `Specimen` |
| `system/RelatedPerson.r` | Read `RelatedPerson` by id (backend capability `bprm_registration`) |
| `system/AuditEvent.rs` | Read and search `AuditEvent` |
| `system/Measure.s` | Search `Measure` |
| `system/MeasureReport.s` | Search `MeasureReport` |
| `system/ValueSet.rs` | Read and search `ValueSet`, and `$expand` |
| `system/CoverageEligibilityRequest.c` | Create a `CoverageEligibilityRequest`; it also needs read on `Patient` and on Coverage, which only `system/*.rs` grants here |

A Backend Services token gets each requested `system/` scope narrowed to the client's registration, and everything registered when `scope` is omitted.
A registered `system/*.rs` covers `system/Patient.rs`; the reverse is not true.
No wildcard write scope is advertised.

## Resource types and interactions

Read by id is `GET /<Type>/<id>` and returns the resource; search is `GET /<Type>?...` and returns a `searchset` Bundle; create is `POST /<Type>`.
Where `/metadata` declares a profile for a type, what is served follows that US Core 6.1.0 profile.
`/metadata` is the authority on what the running deployment serves.

"Launched app" says whether a SMART launch can get the type at all, before the app's request and registration narrow it.
The signed-in user's RPMS chart option (`CIAV VUECENTRIC`) grants read and search of the chart types; RPMS security keys grant only the types their own workflow owns.

| Type | Interactions | Source | Launched app |
|---|---|---|---|
| `Patient` | read, search | RPMS | With the chart option |
| `Practitioner` | read, search | RPMS | With the chart option |
| `PractitionerRole` | read (`<duz>-<division>`), search | RPMS; one role per institution the user may sign on to | With the chart option |
| `Organization` | read | RPMS | With the chart option |
| `Location` | read, search | RPMS | With the chart option |
| `AllergyIntolerance` | read, search | RPMS, plus a configured supplemental provider | With the chart option |
| `Condition` | read, search | RPMS problem list and visit diagnoses | With the chart option |
| `MedicationRequest` | read, search | RPMS | With the chart option |
| `Medication` | read | RPMS pharmacy profile | With the chart option |
| `Observation` | read, search | RPMS vital signs and released lab results, plus a configured supplemental provider | With the chart option |
| `Encounter` | read, search | RPMS visits | With the chart option |
| `ServiceRequest` | read, search | RPMS referrals; only with backend capability `prc_referrals` | Only for a user holding a referral key |
| `Immunization` | read, search | RPMS; only with backend capability `ihs_immunization` | With the chart option |
| `Procedure` | read, search | RPMS | With the chart option |
| `Goal` | read, search | RPMS patient goals | With the chart option |
| `Specimen` | read, search | RPMS released lab specimens | With the chart option |
| `RelatedPerson` | read (`<dfn>-emergency-contact`, `<dfn>-next-of-kin`) | RPMS; only with backend capability `bprm_registration` | Never |
| `AuditEvent` | read, search | This server's audit log | Never |
| `Measure` | search | Measure definitions shipped with the engine | Never |
| `MeasureReport` | search | Not served yet: always an empty Bundle | Never |
| `ValueSet` | read, search | ValueSet files the host app provides | Never |
| `CoverageEligibilityRequest` | create | The configured eligibility adapter; the engine's default adapter is a mock | Never (no key grants create) |

Neither a launched nor a Backend Services token can read `RelatedPerson` today: no launch grants it, and a Backend Services token has no RPMS connection (see [Read many patients](#read-many-patients-backend-services)).

With IRIS or VSAC terminology configured, `ValueSet` search returns an empty Bundle and read by id returns 404.

`CoverageEligibilityRequest` create takes request parameters, not a FHIR resource:

- `patient_dfn` (required);
- `coverage_type` (required): `medicare_a`, `medicare_b`, `medicare_d`, `medicaid`, `private_insurance`, `va_benefits`, `workers_comp`, `auto_insurance`, `state_program` or `tribal_program`;
- `purpose`: `auth-requirements`, `benefits` (the default), `discovery` or `validation`;
- `service_date` (defaults to today) and `provider_npi`.

A missing or unlisted value answers 422 with an OperationOutcome.
Otherwise the answer is 200 with the `CoverageEligibilityResponse` the adapter returns.

## Operations

| Operation | What it does | Scope |
|---|---|---|
| `$expand` | `GET /ValueSet/<id>/$expand`: the ValueSet's expansion from the host app's ValueSet files. With IRIS or VSAC terminology configured it fails with 500 | Read on `ValueSet` |

`POST /Measure/$import` is also routed but is not declared in `/metadata`.
It imports a Measure and needs a `system/` token with create on `Measure`, which is not in `scopes_supported`.

## Launch an app for one user

1. For an EHR launch, a signed-in user opens `/smart/launch?patient=<DFN>` and picks your app. The browser goes to your launch URI with `iss` and `launch`. The `launch` value is good once, for that user, for five minutes. A user who is not signed in is sent to sign in and then lands on the dashboard, not back on `/smart/launch`, so they open it again.
2. Send the user to `/oauth/authorize` with `response_type=code`, `client_id`, `redirect_uri`, `scope`, `state`, `aud` (the base URL), `code_challenge` and `code_challenge_method=S256`, plus `launch` for an EHR launch. PKCE S256 is required for every client.
3. The user signs in with their own RPMS access and verify codes and approves what the app may do. For a standalone launch with `launch/patient`, the user picks a patient.
4. Exchange the code at `/oauth/token` with `grant_type=authorization_code`, `code`, `redirect_uri`, `code_verifier` and your client authentication. A code is good once, for two minutes.

These errors are shown to the user and never redirected back to the app: an unknown client, an unregistered redirect URI, a wrong `aud`; and, after sign-in, a request the session no longer holds, an EHR launch that has ended or belongs to another user, a chosen patient RPMS does not know, and a failed patient lookup.
These go back to the redirect URI with `error` and `state`: `unsupported_response_type`; `invalid_request` (PKCE missing or not S256, an unknown or expired `launch`); `access_denied` (the user denied, or their sign-in session ended); `invalid_scope`.

The token response carries `access_token`, `token_type`, `expires_in`, `scope`, and when they apply `patient`, `need_patient_banner` and `smart_style_url`.
Encounter context is not delivered today: the launch page sends only the app and the patient, and no other path sets an encounter, so the token response never carries `encounter`.
A launched token reads RPMS on the approving user's own RPMS connection, as that user.

## Read many patients (Backend Services)

Post to `/oauth/token` with `grant_type=client_credentials`, `client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer`, `client_assertion` (signed with RS384 only; see [Client assertions](#client-assertions)), and optionally `scope` (a space-separated string).
A token lasts five minutes.

What a Backend Services token can read today:

- `AuditEvent`, `Measure`, `MeasureReport`, `ValueSet` (with `$expand`) and `CoverageEligibilityRequest` create do not read RPMS, so they answer.
- Every RPMS-backed type (`Patient`, `Practitioner`, `PractitionerRole`, `Organization`, `Location`, `AllergyIntolerance`, `Condition`, `MedicationRequest`, `Medication`, `Observation`, `Encounter`, `ServiceRequest`, `Immunization`, `Procedure`, `Goal`, `Specimen`, `RelatedPerson`) answers 503 with the OperationOutcome "This request has no RPMS connection of its own."

The server holds no shared RPMS connection: each signed-in user has their own.
A Backend Services token needs a service account on the deployment's RPMS, which is not wired yet.

## Exports

`/exports` exports one patient's record as five FHIR types plus an audit log and a configuration file.
That is not the whole of an ONC 170.315(b)(10) Electronic Health Information export.
It is not the FHIR Bulk Data `$export` operation either: there is no `$export` route, no group or system-level export, and no `_since`.

- `POST /exports` with `patient_dfn` runs the export for one patient before it answers, and returns 202 with `id` and `status`. Always send `patient_dfn`: without it, the export runs for the record with DFN 1.
- `_type` (or `type`) limits the FHIR files to any of `Patient`, `AllergyIntolerance`, `Condition`, `MedicationRequest` and `Observation`; any other type, and any `_since`, is refused with 400.
- `GET /exports/<id>` returns 200 with a manifest (`transactionTime`, `request`, `requiresAccessToken`, `output`, `error`), or 500 with an OperationOutcome when the export failed.
- `GET /exports/<id>/files/<name>` returns one file: an NDJSON file per FHIR type, `audit_log.csv`, `configuration.json` and `manifest.json`.
- `DELETE /exports/<id>` removes the export and returns 202.
- Exports are kept in the server process's memory: a restart loses them, and another server process does not see them.
- Only the client that created an export can see or delete it; anyone else gets 404.

| Request | Scope it needs |
|---|---|
| `POST /exports` | Create on `Export` (`system/Export.c` registered explicitly, or a wildcard such as `system/*.c`), plus read on all five exported types |
| `GET /exports/<id>` | Read on `Export` (`system/Export.r`) |
| `GET /exports/<id>/files/<name>` | Read on `ExportFile` (`system/ExportFile.r`) |
| `DELETE /exports/<id>` | Delete on `Export` (`system/Export.d`) |

`Export` and `ExportFile` are not FHIR types, none of these scopes is advertised, and a launched app cannot get them.
A Backend Services token registered with such a scope still gets no result today: the export reads RPMS, which it cannot, so the export fails and its status answers 500 "Export failed".

## Token lifetime, refresh and revocation

| Token | Lifetime | What ends it early |
|---|---|---|
| Backend Services | Five minutes | Nothing you can trigger |
| Launched app | Up to an hour, never past the user's browser session (12 hours from sign-in by default) | See below |

A launched token is checked on every API call and ends when any of these happens:

- The browser session it was approved in ends: the user signs out; anyone attempts a sign-in in that browser, successful or not (the old session's token is revoked first); the same user signs in successfully anywhere else; or the session reaches its lifetime.
- The browser session idles out. The idle limit (30 minutes by default, shorter if the user's RPMS setting is shorter) is enforced on that browser's next request, not by the app's calls: the session ends when the user next uses the browser after the limit, and the token with it.
- The user's RPMS connection closes. Each of the app's API calls, like each browser request, keeps the connection open for the idle limit; with neither, it closes and is not reopened. The broker dropping it or a server restart closes it too.
- The app's authorization code is presented a second time.

A token that has ended answers 401 with "Invalid or revoked token" or "Token has expired".
To keep going, a Backend Services client signs a new assertion, and a launched app launches again.

Not yet supported: refresh tokens and `offline_access`, a token revocation endpoint, a token introspection endpoint, and OpenID Connect (`openid`, `fhirUser`, ID tokens).

## Search

- Results come back as a `searchset` Bundle, 20 to a page by default and 100 at most.
- `_count`, `_offset`, `_sort`, `_include`, `_revinclude` and `_elements` are served where `/metadata` declares them.
- Each type's own search parameters are listed by name in `/metadata` and in the table below.
- A search parameter not declared for the type is ignored, not refused, so the Bundle can hold more than you asked for. (`Patient` `identifier` is the one exception: it is applied, but searches SSN only, so it is not declared.) `PractitionerRole` search is the other way round: it refuses any parameter other than `practitioner`, `_count`, `_offset`, `_format` and `_elements` with a 400.
- A declared parameter with a value the server cannot apply gets a 400 OperationOutcome that says why.
- Token parameters (`clinical-status`, `category`, `status`, `intent`, `code`) take `code`, `system|code`, `|code` or `system|`, and comma-separated values match any of them. `Patient` `gender` takes a bare `male`, `female`, `other` or `unknown` only; anything else, `system|code` included, is a 400.
- Date parameters take a prefix (`eq`, `ne`, `gt`, `lt`, `ge`, `le`, `sa`, `eb`) and a date of any precision; repeat the parameter for a range.
- A token bound to one patient reads only that patient.

| Type | Search parameters |
|---|---|
| `Patient` | `_id`, `name`, `birthdate`, `gender` |
| `Practitioner` | `name` |
| `PractitionerRole` | `practitioner` (required: `Practitioner/<duz>` or `<duz>`) |
| `Location` | `name` (required) |
| `AllergyIntolerance` | `patient` (required), `clinical-status` |
| `Condition` | `patient` (required), `category`, `clinical-status` |
| `MedicationRequest` | `patient` (required), `status`, `intent` |
| `Observation` | `patient` (required), `category`, `code`, `date` |
| `Encounter` | `patient` or `_id` (one required), `date` |
| `ServiceRequest` | `patient` or `_id` (one required), `category`, `code`, `authored` |
| `Specimen` | `patient` or `_id` (one required) |
| `Procedure` | `patient` (required), `date` |
| `Goal` | `patient` (required) |
| `Immunization` | `patient` (required), `date` |
| `AuditEvent` | `patient` |
| `Measure`, `MeasureReport`, `ValueSet` | None of their own |

## Errors

Most refusals from a FHIR route are an OperationOutcome. These are not: a closed surface (a bare 404), an unexpected 500, an export file that could not be served (an empty 503), a request whose access could not be recorded (a plain-text 503), and everything from `/oauth/token`.

| Status | Meaning |
|---|---|
| 400 | A declared search parameter has a value the server does not support, or an export asked for a type or `_since` it does not serve |
| 401 | The token is missing, expired or revoked |
| 403 | The token's scope or patient does not cover this request, or RPMS refused the user a lab read |
| 404 | No such record, the type has no read by id yet, the backend capability is missing (`not-supported`), or the surface is closed |
| 422 | A `CoverageEligibilityRequest` or `Measure/$import` with invalid input |
| 429 | Too many requests: wait for `Retry-After` seconds and retry |
| 500 | A failure the server did not map: an RPMS outage on most RPMS-backed types, a configured supplemental provider failing, a failed export's status, or `$expand` with IRIS or VSAC |
| 503 | The request has no RPMS connection of its own (any RPMS-backed type), RPMS did not answer an `Observation` or `Specimen` request, or the access could not be recorded in the audit log: nothing was returned |

Only the `Observation` and `Specimen` routes turn an RPMS outage into 503; elsewhere it can surface as 500.

Rate-limited routes, both token grants among them, allow 300 requests a minute per caller (token, client or signed-in user) and per client IP.
Over that they answer 429 with `Retry-After: 60`: an OperationOutcome on FHIR routes, and the plain text `Too Many Requests` at `/oauth/token`.

`/oauth/token` answers errors as OAuth JSON (`error`, `error_description`):

| Grant | Status | `error` | When |
|---|---|---|---|
| `authorization_code` | 401 | `invalid_client` | Client authentication failed |
| `authorization_code` | 400 | `invalid_grant` | The code is unknown, used, expired or for another client; `redirect_uri` or `code_verifier` does not match; or the user's session has ended |
| `client_credentials` | 400 | `unsupported_grant_type` | Any `grant_type` other than these two |
| `client_credentials` | 400 | `invalid_request` | `client_assertion_type` is wrong, or `client_assertion` or `scope` is not a string |
| `client_credentials` | 400 | `invalid_client` | No `client_assertion` |
| `client_credentials` | 401 | `invalid_client` | Client authentication failed, including a client with no organization or a second organization recorded |
| `client_credentials` | 400 | `invalid_scope` | No requested scope is within the registration |

## Transport

Deployments serve the API over TLS, terminated in front of the app.
Certification status and the open gaps are in [`certification/inferno-g10-gaps.md`](certification/inferno-g10-gaps.md).

## Service base URLs

[`service-base-urls.json`](service-base-urls.json) is the list of service base URLs in the 45 CFR 170.404(b)(2) format: a FHIR R4 Bundle of type `collection` holding one `Endpoint` per deployment and the `Organization` each one names.

- Each `Endpoint` has `status`, `connectionType` `hl7-fhir-rest`, `payloadType`, `address` (the service base URL) and `managingOrganization`.
- Each `Organization` has an `identifier`, a `name`, an `address` (its location) and an `endpoint` referencing its `Endpoint`.

The identifier should be the facility's real identifier (an NPI, CCN or HL7 OID); the template's value is a placeholder.

The file in this repository is a template: its entries are synthetic examples, with `status` `test` and `example.org` addresses.
The operator replaces them with one entry per deployment, publishes the file where anyone can fetch it without signing in or any other barrier, and reviews it at least every quarter.

## Terms of use

> **PLACEHOLDER — the business must fill this in.**

## Fees

> **PLACEHOLDER — the business must fill this in.**
