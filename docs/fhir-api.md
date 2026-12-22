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

Read these two documents first. Neither needs a token, and both are built from what the running version serves, so they never claim more than it does:

- `<base>/metadata`: the CapabilityStatement, with every resource type, interaction, search parameter and operation served, and the authorize and token URLs in `rest.security`.
- `<base>/.well-known/smart-configuration`: the authorize and token endpoints, grant types, client authentication methods and signing algorithms, `scopes_supported`, PKCE methods and SMART capabilities.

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
- the scopes it needs, for example `launch launch/patient patient/*.rs user/*.rs`.

The operator records a client with those redirect URIs, launch URI, scopes, whether it is confidential, and its `jwks_uri` or a client secret.
You get back a `client_id`, and the `client_secret` if you chose one.

| Client type | How it authenticates at `/oauth/token` |
|---|---|
| Public | `client_id` and PKCE alone; sending a secret is refused |
| Confidential symmetric | `client_secret`, by HTTP Basic or in the request body (Basic wins when both are sent) |
| Confidential asymmetric | A `client_assertion` JWT signed with RS384 or ES384, verified against your `jwks_uri` |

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

## Scopes

Scopes use the SMART v2 form `<context>/<Type or *>.<permissions>`, with permissions from `c` (create), `r` (read by id), `u`, `d` and `s` (search), in that order.
Tokens always carry v2.

v1 scopes are accepted, in a request and in a registration, and are translated: `.read` becomes `.rs`, `.write` becomes `.cud`, and `.*` becomes `.cruds`.
A scope the server cannot read grants nothing and is dropped, including granular v2 scopes with a query (`patient/Observation.rs?category=...`), `openid`, `fhirUser` and `offline_access`.
The `scope` in the token response is what you actually got.

### `patient/`, `user/` and launch scopes

These are for SMART App Launch only.

- `patient/<Type>.<p>` reads one patient's record. The token is bound to that patient: a read or search naming another patient is refused with 403. `patient/` scopes are granted only when the launch has a patient.
- `user/<Type>.<p>` reads whatever the signed-in user may read in RPMS, any patient.
- `launch` is granted for an EHR launch that sent `launch` and asked for this scope.
- `launch/patient` asks for a patient on a standalone launch: the user picks one after signing in, if they can search patients. It is granted when the launch has a patient.

What a launched app gets is what it asked for, within its registration, within the signed-in user's own RPMS access.
The user's access comes from their RPMS options and security keys at sign-on; a wildcard request is granted as the user's own per-type scopes, never as a wildcard.
If nothing clinical can be granted, the app gets `invalid_scope`.

### `system/` scopes (Backend Services)

These are the scopes `scopes_supported` advertises when the backend provides every capability.

| Scope | Grants |
|---|---|
| `system/*.rs` | Read by id and search of every resource type |
| `system/Patient.rs` | Read and search `Patient` |
| `system/Practitioner.rs` | Read and search `Practitioner` |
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
There is no wildcard write.

## Resource types and interactions

Read by id is `GET /<Type>/<id>`, search is `GET /<Type>?...`, and create is `POST /<Type>`.
`/metadata` is the authority on what the running deployment serves.

| Type | Interactions | Source |
|---|---|---|
| `Patient` | read, search | RPMS |
| `Practitioner` | read, search | RPMS |
| `Organization` | read | RPMS |
| `Location` | read, search | RPMS |
| `AllergyIntolerance` | read, search | RPMS, plus a configured supplemental provider |
| `Condition` | read, search | RPMS problem list and visit diagnoses |
| `MedicationRequest` | read, search | RPMS |
| `Medication` | read | RPMS pharmacy profile |
| `Observation` | read, search | RPMS vital signs and released lab results, plus a configured supplemental provider |
| `Encounter` | read, search | RPMS visits |
| `ServiceRequest` | read, search | RPMS referrals; only with backend capability `prc_referrals` |
| `Immunization` | read, search | RPMS; only with backend capability `ihs_immunization` |
| `Procedure` | read, search | RPMS |
| `Goal` | read, search | RPMS patient goals |
| `Specimen` | read, search | RPMS released lab specimens |
| `RelatedPerson` | read (`<dfn>-emergency-contact`, `<dfn>-next-of-kin`) | RPMS; only with backend capability `bprm_registration` |
| `AuditEvent` | read, search | This server's audit log |
| `Measure` | search | Measure definitions shipped with the engine |
| `MeasureReport` | search | Not served yet: always an empty Bundle |
| `ValueSet` | read, search | ValueSet files the host app provides; empty with IRIS or VSAC terminology configured |
| `CoverageEligibilityRequest` | create | The configured eligibility adapter; the engine's default adapter is a mock |

`CoverageEligibilityRequest` create takes `patient_dfn`, `coverage_type`, `provider_npi`, `service_date` and `purpose` as request parameters, not a FHIR resource.

## Operations

| Operation | What it does | Scope |
|---|---|---|
| `$expand` | `GET /ValueSet/<id>/$expand`: the ValueSet's expansion | Read on `ValueSet` |

`POST /Measure/$import` is also routed but is not declared in `/metadata`.
It imports a Measure and needs a `system/` token with create on `Measure`, which is not in `scopes_supported`.

## Launch an app for one user

1. For an EHR launch, a signed-in user opens `/smart/launch?patient=<DFN>` (optionally `&encounter=<visit>`) and picks your app. The browser goes to your launch URI with `iss` and `launch`. The `launch` value is good once, for that user, for five minutes.
2. Send the user to `/oauth/authorize` with `response_type=code`, `client_id`, `redirect_uri`, `scope`, `state`, `aud` (the base URL), `code_challenge` and `code_challenge_method=S256`, plus `launch` for an EHR launch. PKCE S256 is required for every client.
3. The user signs in with their own RPMS access and verify codes and approves what the app may do. For a standalone launch with `launch/patient`, the user picks a patient.
4. Exchange the code at `/oauth/token` with `grant_type=authorization_code`, `code`, `redirect_uri`, `code_verifier` and your client authentication. A code is good once, for two minutes.

An unknown client, an unregistered redirect URI or a wrong `aud` is shown to the user and never redirected back to the app.
Every other error goes back to the redirect URI with `state`.

The token response carries `access_token`, `token_type`, `expires_in`, `scope`, and when they apply `patient`, `encounter`, `need_patient_banner` and `smart_style_url`.
A launched token reads RPMS on the approving user's own RPMS connection, as that user.

## Read many patients (Backend Services)

Post to `/oauth/token` with `grant_type=client_credentials`, `client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer`, `client_assertion`, and optionally `scope` (a space-separated string).
The assertion is a JWT signed with RS384 only, with `iss` and `sub` both your `client_id`, `aud` the token endpoint URL that smart-configuration publishes, `exp` no more than five minutes ahead, and a `jti` not used before.
A token lasts five minutes.

What a Backend Services token can read today:

- `AuditEvent`, `Measure`, `MeasureReport`, `ValueSet` (with `$expand`) and `CoverageEligibilityRequest` create do not read RPMS, so they answer.
- Every RPMS-backed type (`Patient`, `Practitioner`, `Organization`, `Location`, `AllergyIntolerance`, `Condition`, `MedicationRequest`, `Medication`, `Observation`, `Encounter`, `ServiceRequest`, `Immunization`, `Procedure`, `Goal`, `Specimen`, `RelatedPerson`) answers 503 with the OperationOutcome "This request has no RPMS connection of its own."

The server holds no shared RPMS connection: each signed-in user has their own.
A Backend Services token needs a service account on the deployment's RPMS, which is not wired yet.

## Exports

`/exports` is a single-patient Electronic Health Information export (ONC 170.315(b)(10)).
It is not the FHIR Bulk Data `$export` operation: there is no `$export` route, no group or system-level export, and no `_since`.

- `POST /exports` with `patient_dfn` runs the export for one patient before it answers, and returns 202 with `id` and `status`. Always send `patient_dfn`: without it, the export runs for the record with DFN 1.
- `_type` (or `type`) limits the FHIR files to any of `Patient`, `AllergyIntolerance`, `Condition`, `MedicationRequest` and `Observation`; any other type, and any `_since`, is refused with 400.
- `GET /exports/<id>` returns 200 with a manifest (`transactionTime`, `request`, `requiresAccessToken`, `output`, `error`), or 500 with an OperationOutcome when the export failed.
- `GET /exports/<id>/files/<name>` returns one file: an NDJSON file per FHIR type, `audit_log.csv`, `configuration.json` and `manifest.json`.
- `DELETE /exports/<id>` removes the export.
- Exports are kept in the server process's memory: a restart loses them, and another server process does not see them.

`POST /exports` needs create permission on `Export`, which is not a FHIR type, so only a wildcard write such as `system/*.c` grants it, plus read on all five exported types.
No advertised scope grants it, and a launched app cannot get it.
A Backend Services token registered with such a scope still gets no result today: the export reads RPMS, which it cannot, so the export fails and its status answers 500 "Export failed".

## Token lifetime, refresh and revocation

| Token | Lifetime | What ends it early |
|---|---|---|
| Backend Services | Five minutes | Nothing you can trigger |
| Launched app | Up to an hour, never past the user's session | The user signs out; their session goes idle (30 minutes by default, shorter if their RPMS setting is shorter) or reaches its 12-hour limit; the same user signs in again; their RPMS connection is closed; the app's authorization code is presented a second time |

A token that has ended answers 401 with "Invalid or revoked token" or "Token has expired".
To keep going, a Backend Services client signs a new assertion, and a launched app launches again.

Not yet supported: refresh tokens and `offline_access`, a token revocation endpoint, a token introspection endpoint, and OpenID Connect (`openid`, `fhirUser`, ID tokens).

## Search

- Results come back as a `searchset` Bundle, 20 to a page by default and 100 at most.
- `_count`, `_offset`, `_sort`, `_include`, `_revinclude` and `_elements` are served where `/metadata` declares them.
- Token parameters take `code`, `system|code`, `|code` or `system|`.
- Date parameters take a prefix (`eq`, `ne`, `gt`, `lt`, `ge`, `le`, `sa`, `eb`) and a date of any precision; repeat the parameter for a range.
- A value the server cannot apply gets a 400 OperationOutcome that says why, so a result is always the search you sent.
- Most clinical types need `patient`, and a token bound to one patient reads only that patient.

## Errors

Every refusal from a FHIR route is an OperationOutcome, except a closed surface, which is a bare 404.

| Status | Meaning |
|---|---|
| 400 | The search has a value the server does not support |
| 401 | The token is missing, expired or revoked |
| 403 | The token's scope or patient does not cover this request |
| 404 | No such record, the type has no read by id yet, or the surface is closed |
| 429 | Too many requests: wait for `Retry-After` seconds and retry |
| 503 | RPMS could not answer, or the request has no RPMS connection of its own: nothing was read |

## Transport

Deployments serve the API over TLS, terminated in front of the app.
Certification status and the open gaps are in [`certification/inferno-g10-gaps.md`](certification/inferno-g10-gaps.md).

## Service base URLs

[`service-base-urls.json`](service-base-urls.json) is the list of service base URLs in the 45 CFR 170.404(b)(2) format: a FHIR R4 Bundle of type `collection` holding one `Endpoint` per deployment and the `Organization` each one names.

- Each `Endpoint` has `status`, `connectionType` `hl7-fhir-rest`, `payloadType`, `address` (the service base URL) and `managingOrganization`.
- Each `Organization` has an `identifier`, a `name` and an `address` (its location).

The file in this repository is a template: its entries are synthetic examples, with `status` `test` and `example.org` addresses.
The operator replaces them with one entry per deployment, publishes the file where anyone can fetch it without signing in or any other barrier, and reviews it at least every quarter.

## Terms of use

> **PLACEHOLDER — the business must fill this in.**

## Fees

> **PLACEHOLDER — the business must fill this in.**
