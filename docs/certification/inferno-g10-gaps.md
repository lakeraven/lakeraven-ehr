# Inferno (g)(10): what the test kit asks, and what lakeraven-ehr serves

The ONC Certification (g)(10) Standardized API test kit has never been run against this engine (#261).
This maps each of its test groups to what `main` serves, from the code and the tests, not from other docs.
Read on 2026-11-03 against test kit **v8.1.0** (us_core_test_kit 1.2.0, smart_app_launch_test_kit 1.0.3), suite options US Core 6.1.0, SMART App Launch 2.0.0, Bulk Data 2.0.0.
The deployed stack's `/metadata` and `.well-known/smart-configuration` matched `main` that day.

The runbook for running the kit is at the end.

## Summary

| Group | Met | Partial | Missing |
|---|---|---|---|
| 1 Standalone Patient App (full access) | 4 | 3 | 2 |
| 2 Standalone Patient App (limited access) | 0 | 0 | 2 |
| 3 EHR Practitioner App | 2 | 2 | 0 |
| 10 Single Patient API (US Core 6.1.0) | 10 | 9 | 9 |
| Multi-Patient API (Bulk Data) | 3 | 1 | 4 |
| 9 Additional authorization tests | 7 | 1 | 2 |
| 11 Visual inspection and attestation | 1 | 0 | 6 |

SMART authorization-code launch (#839) is served, and a launched token reads RPMS on its user's own connection (the user/patient half of #844).
A `system/` token still has no RPMS connection, so the Bulk Data reads answer 503 until a service account is wired (#844, ADR 0011 §6).
The launch rows below are marked met from the engine's own tests; Inferno has not run them yet.

## Gaps

State: **met** (the kit's check should pass), **partial** (some of it is served), **missing**.
Evidence is file:line on `main`; tests are named where they prove the behaviour.

### 1 Standalone Patient App, full access

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| `.well-known/smart-configuration` served, unauthenticated, JSON | met | `config/routes.rb:105`; `test/controllers/lakeraven/ehr/smart_configuration_controller_test.rb` | |
| `code_challenge_methods_supported` includes S256 | met | `app/services/lakeraven/ehr/smart_discovery.rb:47` | |
| `authorization_endpoint`, authorization-code grant, confidential symmetric client, PKCE S256 | met | `smart_authorizations_controller.rb`, `smart_tokens_controller.rb`; `test/integration/smart_authorization_code_test.rb`, live `live_smart_launch_test.rb` | #839 |
| Capabilities: `launch-standalone`, `context-standalone-patient`, `permission-patient`, `permission-offline`, `client-public`, `client-confidential-symmetric`, `sso-openid-connect`, `authorize-post` | partial | all advertised and served except `permission-offline` (#840) and `sso-openid-connect` (#841) (`smart_discovery.rb`) | #840, #841 |
| Scopes `launch/patient openid fhirUser offline_access` + `patient/X.rs` for 26 USCDI types granted, v2 syntax | partial | `launch/patient` and `patient/` scopes granted within the user's RPMS access (`LaunchScopePolicy`); `openid fhirUser offline_access` not granted; most types not served | #840, #841, #848, #849 |
| OpenID Connect: `openid-configuration`, JWKS, RS256 `id_token`, `fhirUser` resolves | missing | none routed | #841 |
| Token refresh with and without `scope`; invalid refresh refused | missing | no refresh tokens (`BackendServicesController::TOKEN_LIFETIME` 5 min, no `refresh_token`) | #840 |
| Request without a token gets 401 | met | `SmartAuthentication#authenticate_smart_token!`; `test/controllers/lakeraven/ehr/smart_auth_test.rb` | |
| Unrestricted access: a patient search succeeds for every USCDI type | partial | a launched token reads on its user's connection; 9 types not routed | #849 |

### 2 Standalone Patient App, limited access

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| User deselects resource types on an authorization screen | missing | no authorization screen | #843 |
| Granted types readable, others refused | missing | per-type scope checks exist (`ApplicationController#authorize_fhir_scope!`), but no launch issues a patient token | #843, #839 |

### 3 EHR Practitioner App

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| EHR launch from Inferno's launch URI to `authorize` (POST), `launch` scope | met | `smart/launch` sends a signed-in user's patient to the app's registered launch URI; authorize takes GET and POST; `smart_launch_context_test.rb` | #839 |
| Capabilities `launch-ehr`, `context-ehr-patient`, `context-ehr-encounter`, `context-banner`, `context-style`, `permission-user` | partial | all served and advertised (`smart_discovery.rb`); a launch's `encounter` is a visit of its patient, read by id | #845 |
| Token response `patient`, `encounter` (readable), `need_patient_banner`, `smart_style_url` | met | all four in the token response (`smart_tokens_controller.rb`) | #845 |
| `user/X.rs` scopes, OIDC, refresh | partial | `user/` scopes granted within the user's RPMS access; no OIDC or refresh | #840, #841 |

### 10 Single Patient API, US Core 6.1.0

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| CapabilityStatement: FHIR 4.0.1, JSON, US Core IG, every USCDI type claimed | partial | `app/services/lakeraven/ehr/fhir/capability_statement.rb:24-25,129-130`; 17 of 26 types claimed; `test/integration/capability_statement_test.rb` | #849, #334 |
| Patient: read; `_id`, `identifier`, `name`, `birthdate+name`, `gender+name` | partial | read and `_id`/`name`/`birthdate`/`gender` (`search_capabilities.rb:60-75`); `identifier` resolves SSN only and is undeclared | #846 |
| AllergyIntolerance: `patient`, read | met | search and read (`PatientScopedRead`); `clinical-status` added in #852; `fhir_read_by_id_test.rb`, live `live_fhir_read_test.rb` | #845 |
| Condition (problems/health concerns): `patient`, `patient+category`, read | met | `patient`, `category` and `clinical-status` (#852); read (`PatientScopedRead`) | #845 |
| Condition encounter-diagnosis profile | met | V POV rows (`Condition.from_pov_row`, `BGOVPOV RECENT`); live `live_fhir_read_test.rb` | #848 |
| MedicationRequest: `patient+intent`, `patient+intent+status`, read; Medication by reference | met | `intent` (#852), `status`; read (`PatientScopedRead`); a coded order (RxNorm held in the RPMS medication profile) references a Medication (read, `_include=MedicationRequest:medication`), an uncoded one stays inline; the demo build has no order to read live | #845 |
| Observation vital-signs profiles: `patient+category`, `patient+code`, `patient+category+date`, read | met | `category`, `code` and `date` with prefixes; read (`PatientScopedRead`) | #845 |
| Observation pulse oximetry | partial | RPMS O2 with LOINC 2708-6 and 59408-5 and the `us-core-pulse-oximetry` profile (`observation.rb`); the must-support `component:FlowRate` and `component:Concentration` are not served (RPMS O2 RATE is not read), so the kit's must-support test fails | #1027 |
| Observation head circumference, pediatric BMI-for-age, pediatric weight-for-height, OFC percentile | met | the V MEASUREMENT types HC, BMIP, WLP, HCP (BGOVMSR LAST), each with its US Core profile in `meta.profile` (`observation.rb`, `observation_gateway.rb`); the percentiles are RPMS's stored values, none computed; CI validates a sample of each; `us-core-vital-signs` stays the one declared `supportedProfile` | #1027 |
| Observation pregnancy status, pregnancy intent, occupation | missing | no RPMS source the engine reads: see RPMS limits | #1027, #848 |
| Observation lab, clinical-result, smoking status, screening-assessment | missing | Observation declares `us-core-vital-signs` only (`capability_statement.rb:41`) | #848 |
| Encounter: `_id`, `patient`, `date+patient`, read | met | RPMS visits as US Core Encounters, `_id`, `patient`, `date` with prefixes, read; live `live_fhir_read_test.rb` | #846 |
| Immunization, Procedure: `patient`, (`patient+date`), read | met | `patient` and `date` with prefixes; read (`PatientScopedRead`) | #845 |
| ServiceRequest: `_id`, `patient`, `patient+category`, `patient+code`, `patient+category+authored`, read | met | `_id`, `patient`, `category`, `code`, `authored` with prefixes, read (`PatientScopedRead`); the demo build has no referral to read live | #846 |
| Location `name`, `address`; Organization, Practitioner read | partial | reads served; Location `name` (start of name, `DDR LISTER`), live `live_fhir_read_test.rb`; `#44` holds no address to search | #846 |
| Goal: `patient`, read | partial | served from RPMS PATIENT GOALS (#9000093) through `BEHOPGAP GETGOAL` (`RpmsRpc::PatientGoal.for_patient`); `goals_controller.rb`, `Goal.from_rpms_row`; a deleted, unset or unnamed goal is not served; two goals with the same goal number at different facilities: the later-filed one replaces the earlier, even when it is deleted (GETGOAL keys its reply by goal number); a patient whose last goal has no reason cannot be read (the pinned rpms-rpc parser raises; fails closed); the demo build holds no goal for a panel patient, so no live engine read yet; the gem's read is proven live on bcer-9.0-20261124-60d39b6-ydb (rpms-rpc `test/live/patient_goal_live_test.rb`); US Core validation is the CI job; `goals_controller_test.rb` | #1029 |
| CarePlan, CareTeam | missing | RPMS sources found in the registry, no rpms-rpc read yet; see RPMS limits below | #1029, #330 |
| Coverage | missing | not routed as FHIR Coverage | #239 |
| Implantable Device | missing | not routed; RPMS keeps implants in #9000091, but VueCentric's read fails on the build this repo runs (`compose.yml`) and rpms-rpc has no read yet (see RPMS limits) | #331, #334, #1030 |
| DiagnosticReport (lab, note), DocumentReference | missing | not routed | #249, #334 |
| Specimen: `_id`, `patient`, read | partial | released lab specimens from `ORWLRR INTERIMG` (`RpmsRpc::Lab.results`, `LabGateway.released_results`), `_id` and `patient`, read (`PatientScopedRead`); `type` is RPMS's specimen name as text, with no SNOMED CT code; `us-core-specimen` is not declared until the CI validator passes it; `test/controllers/lakeraven/ehr/specimens_controller_test.rb` | #1024, #849 |
| MedicationDispense | missing | not routed; no structured fill record to serve (RPMS limits, below) | #1024, #849 |
| QuestionnaireResponse | missing | not routed | #849, #367 |
| RelatedPerson | partial | read by id only (`<dfn>-emergency-contact`, `<dfn>-next-of-kin`), with backend capability `bprm_registration`; no search, and no launch grants it; `related_people_controller_test.rb` | #1022, #849 |
| PractitionerRole | partial | read and `practitioner` search served (one role per INSTITUTION, `RpmsRpc::Practitioner.roles`); no US Core profile declared: no telecom or endpoint source for pd-1; `specialty` search refused (no coded specialty) | #1031, #367 |
| `_revinclude=Provenance:target` on every profile search; Provenance read | missing | declared on Patient only (`search_capabilities.rb:74`); no Provenance route | #847 |
| Must-support coverage across the test patients (USCDI v3 elements) | partial | CI validates the served types against US Core 6.1.0 (`.github/workflows/ci.yml` job "US Core 6.1.0 validation"), but validation is not must-support coverage | #360, #564 |
| Reference resolution | met | Patient, Practitioner, Organization, Location, Encounter readable; live `live_fhir_read_test.rb` | #845 |

### Multi-Patient API (Bulk Data 2.0.0)

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| Backend Services token: `client_credentials`, `private_key_jwt`, JWKS by URL | met | `backend_services_controller.rb:36-113,131`; `test/controllers/lakeraven/ehr/backend_services_controller_test.rb` | |
| Refuses bad `grant_type`, bad `client_assertion_type`, bad JWT; response has `access_token`, `token_type`, `expires_in`, `scope` | met | `backend_services_controller.rb:37-46,104-109` | |
| Signing algorithm the kit offers (RS384 or ES384) | met | `ALLOWED_ALGORITHMS = RS384` (`backend_services_controller.rb:25`); the tester picks RS384 | |
| CapabilityStatement declares Group `export` operation | missing | not declared, no Group | #216 |
| `GET Group/{id}/$export` with `Accept`/`Prefer: respond-async`, 202 + `Content-Location` | missing | export is `POST /exports` for one patient, defaulting to patient 1 (`exports_controller.rb:95`) | #216, #237 |
| Status polling 202 then 200 manifest with absolute `url`s, `requiresAccessToken`; DELETE cancels then 404 | partial | `exports_controller.rb` show/destroy exist on `/exports/:id`; not the Bulk Data shapes | #216 |
| NDJSON for every US Core type across at least two patients | missing | `EhiExportService::FHIR_RESOURCE_TYPES` is 5 types, one patient | #216, #849 |
| `system/` token reads RPMS | missing | 503: no service account (ADR 0011 §6) | #844 |

### 9 Additional authorization tests

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| 9.2 Public client standalone launch | met | `smart_launch_client_types_test.rb` | #839 |
| 9.3 Token revocation: revoked token and its refresh token refused | partial | revoked tokens are refused on reads (`smart_authentication.rb:42`); no way to revoke a patient's grant, no refresh token | #842, #840 |
| 9.4 Invalid `aud` gets no code | met | an error page, no redirect (`smart_authorization_code_test.rb`) | #839 |
| 9.6 Bad code and bad `client_id` refused at token endpoint | met | `smart_authorization_code_test.rb` | #839 |
| 9.7 PKCE S256 required (no / blank / wrong / plain verifier refused) | met | `smart_authorization_code_test.rb` | #839 |
| 9.9 EHR launch with patient scopes | met | `smart_launch_context_test.rb` | #839 |
| 9.11 Token introspection | missing | no `introspection_endpoint` | #842 |
| 9.12 Asymmetric client launch | met | RS384 or ES384 assertion (`smart_launch_client_types_test.rb`) | #839 |
| 9.13 v1 scopes granted | met | granted as v2 (`smart_authorization_code_test.rb`) | #839 |
| 9.14, 9.15 Fine-grained and granular category scopes | missing | | #843 |

### 11 Visual inspection and attestation

| Requirement | State | Evidence | Issue |
|---|---|---|---|
| TLS 1.2 or higher | met | the deployed stack serves HTTPS with a trusted certificate (#261 comment, 2026-11-03); attest | |
| Test01/02 registration documented; Test07/09 public, complete documentation; public base-URL list | missing | | #850 |
| Test03 authorization screen; Test04 patient told of `offline_access` | missing | | #843, #840 |
| Test05/13 and refresh attestation: refresh tokens of at least 3 months, issued to native apps | missing | | #840 |
| Test08 multi-patient data no greater than pre-authorized scopes | missing | depends on Group export | #216, #850 |
| Test10 JWKS not cached past cache-control | missing | `ClientJwks` caches for a fixed TTL (`client_jwks.rb:50`) | #850 |
| Bulk `_since` semantics | missing | `_since` refused today (`exports_controller.rb`, `render_since_unsupported`) | #216, #850 |

## RPMS limits

Some US Core data has no RPMS source the engine reads today. Each is recorded in its issue, not worked around with our own M code:
- Provenance: RPMS keeps none; it is derived from the entering user, facility and date (#847).
- MedicationDispense (#1024): the REMOTE PROCEDURE (#8994) registry of the pinned build, `bcer-9.0-20261124-60d39b6-ydb-demo` (compose.yml's default), was captured live on 2026-12-20 with the pinned rpms-rpc's paged `DDR LISTER` in `CIAV VUECENTRIC` (5,592 names).
  It registers no `PSO` RPC; the medication reads it does register are `BEHORXFN GETRXS`, `APSPFNC GETRXS`, `ORWPS ACTIVE`, `ORWPS DETAIL`, `ORWPS MEDHIST`, `ORQQPS LIST` and `ORQQPS DETAIL`, and rpms-rpc reads none of them as one record per fill.
  The pinned rpms-rpc (7a74e2f) sends `BEHORXFN GETRXS` (`Medication.profile`), which gives each prescription's last fill date, quantity and days supply, not each fill; `ORWPS DETAIL` and `ORQQPS DETAIL` answer the prescription as report text.
  A MedicationDispense built from the last fill would invent its status and lose every earlier fill, so none is served.
  On the pinned build, of synthetic DFNs 1 to 12 only DFN 2 has outpatient prescriptions (two), and neither records a fill, so there is also nothing to read live.
  Serving it needs an rpms-rpc read of the PRESCRIPTION (#52) fills through a registered RPC first.
  The test kit's MedicationDispense searches get a 404 (the type is not routed or declared), so that group cannot pass.
- Specimen (#1024): served from `ORWLRR INTERIMG`, registered on the same captured registry. Only a released specimen is served (`LabGateway.released_results`: final, with a released date; INTERIMG itself lists a chemistry specimen only once its report is completed), and RPMS gives the specimen's name, not a SNOMED CT code.
  A search or read walks the patient's whole lab history, one `ORWLRR INTERIMG` call (and one audit row) per specimen, because RPMS has no read of one specimen by an id the engine can hold; a patient with a long history makes a slow read, which fails as an error, never as fewer specimens.
  `RpmsRpc::Lab.results` raises when a step does not move older (two specimens collected at the same instant), so such a patient's Specimen search and read answer 503 every time until rpms-rpc steps past it.
  A specimen RPMS gives no name has no `type`, which `us-core-specimen` requires (1..1); that is one reason the profile is not declared yet.
- To recapture the registry: `bin/cloud_rpms up` in rpms-rpc with `RPMS_TAG=` the build, sign on as the synthetic provider, and list `registry_names` in `CIAV VUECENTRIC` the way `RpmsRpc::CiaClient#served_rpcs` does; the names above are read from that list, not from FOIA source.
- Lab result Observations: need the lab profile declared and validated (#848).
- Pregnancy status, pregnancy intent, occupation (#1027): the MEASUREMENT TYPE file (#9999999.07) has no such type (its 83 types read live on bcer-9.0-20261124-60d39b6-ydb-demo, 2026-12-21), and neither the vitals read (ORQQVI VITALS) nor the measurement read (BGOVMSR LAST) returns one.
  The REPRODUCTIVE FACTORS file (#9000017) exists on that build, empty, and no rpms-rpc read serves it; a pregnancy-status read needs one there first.
  The kit's searches for these three profiles (`patient`+`code`) get an empty Bundle, so their tests skip ("No Observation resources appear to be available") and those groups cannot pass.
- Implantable devices (#1030): RPMS keeps them in PATIENT IMPLANTED DEVICES (#9000091, `^AUPNPDEV`), one entry per implant with its category, patient, implant date and status, and one row per device in its DEVICE subfile (#9000091.4): DEVICE (.01, meant for the device identifier), SERIAL # (.03), LOT_BATCH (.04), MANUFACTURED DATE (.05), EXPIRATION DATE (.06), ID ISSUING AGENCY (8.01) and UDI (9.01, the carrier as entered). VueCentric files and reads them through the `BEHOIMP` RPCs (BEH 1.1 patches 073001 and 073003), all registered under CIAV VUECENTRIC. Read on build `bcer-9.0-20261124-60d39b6-ydb-demo` (this repo's `compose.yml` default) on 2026-12-21:
  - The demo build has no implant on file (`^AUPNPDEV` holds no entry), so on that build there is nothing to serve from the seed data.
  - `BEHOIMP PTDEVLST`, VueCentric's list read, fails for any patient with an implant: `COMMENTS^BEHOIMP1` has no quit before the label `DEVICES(TIEN)`, and YottaDB refuses to fall through into a label with a formal list (`%YDB-E-FALLINTOFLST` at `COMMENTS+12^BEHOIMP1`). Seen after filing two synthetic implants with `BEHOIMP SAVE` in a disposable container. It answers only for a patient with none. The fall-through is unconditional in the code, and the list walks `AC`, a plain index on PATIENT (.02) like `C` (both are `^AUPNPDEV("AC"|"C",patient,entry)` sets in the DD), so it holds for every entry of any status, not only the two active ones filed here. `BEHOIMP1` is byte-identical in `bcer-9.0-20261201-80fce9e-ydb`, the only published bcer release on 2026-12-21.
  - FileMan reads (`DDR LISTER` on #9000091 by its `C` patient index, and on #9000091.4 within an entry) return those fields as the provider persona. rpms-rpc has no read of either yet: no `BEHOIMP`, `AUPNPDEV` or `9000091` in its `lib/` at the pin `7a74e2f` or at its main `6d2dd40`.
  - When the device identifier is not sent, `BEHOIMP SAVE` files the text `Not Provided` in DEVICE (.01); it can also file a bare number there from an `IEN` tag, and the UDI may be empty. DEVICE is free text and nothing validates it. A reader takes .01 as a device identifier only when ID ISSUING AGENCY (8.01) is present and .01 is well formed for it (for GS1, 14 digits), and, when the UDI holds a device identifier, only when the two agree; otherwise it serves none. It never invents a UDI. Serial, lot and dates come from their own stored fields; a production identifier that is neither stored nor in the UDI stays empty, and a UDI is never filled in from them.
  - Serving US Core Implantable Device needs that read in rpms-rpc first (its own PR, then a pin past its merge), or a build whose `BEHOIMP PTDEVLST` answers. Until then `Device.for_patient` answers `[]` because no `DeviceGateway` exists (`device.rb`, `rescue NameError`): that empty list means not read, not no devices, and must not be served. One caller already takes it as an answer: the device rule in `ClinicalDecisionSupportService#evaluate_devices` raises no device alert on it, so no device alert means not checked. The next slice does not bump the pin to an unmerged rpms-rpc commit, does not patch `BEHOIMP1` or add M code of its own, and parses no more of a UDI than `UdiParser` reads.
- CarePlan and CareTeam (#1029): both have an RPMS source in the REMOTE PROCEDURE (#8994) registry of build bcer-9.0-20261124-60d39b6-ydb, captured from the running broker on 2026-12-21; neither has an rpms-rpc read at the engine's pin (7a74e2f), so each needs one there first.
  - CarePlan: `BGOCPLAN GET` (GET^BGOCPLAN) answers a problem's care-plan (C) and goal (G) entries, one problem at a time. The demo build holds no CARE PLAN (#9000092) entries.
  - CareTeam: `BEHOPTPC GETBDP` (GETBDP^BEHOPTPC, ALLDP^BDPAPI) answers the patient's designated providers, one row per category with the provider's name and #200 IEN. rpms-rpc reads it only for the chart banner's primary-provider name. `ORWPT1 PRCARE` and `SC PRIMARY CARE TEAM` are also registered. The demo build has no designated providers.
  - Goal is served from PATIENT GOALS only; the problem-level goals `BGOCPLAN GET` returns are not read yet.
- Goal (#1029): BEHOPGAP GETGOAL keys its reply by goal number, which RPMS numbers per facility, so of two goals with the same goal number at different facilities the later-filed one replaces the earlier, even when it is deleted or not set (then neither is served); a full read needs another path in rpms-rpc (PATIENT GOALS by its AC index). The pinned rpms-rpc PatientGoal parser raises when the last goal in the reply has no reason, because the trailing empty line does not arrive; every Goal read for that patient then fails, until rpms-rpc accepts missing trailing lines and the engine's pin moves.

## Runbook: running the kit against a deployed stack

For a person to run: an agent cannot start Inferno or sign in.

### 1. Choose an Inferno

- **Hosted (recommended):** https://inferno.healthit.gov/suites/g10_certification.
  Its base URL is `https://inferno.healthit.gov/suites`, so its URIs are:
  - redirect `https://inferno.healthit.gov/suites/custom/smart/redirect`
  - launch `https://inferno.healthit.gov/suites/custom/smart/launch`
  - Bulk Data JWKS `https://inferno.healthit.gov/suites/custom/g10_certification/.well-known/jwks.json`
  The stack fetches that JWKS when Inferno asks for a Backend Services token, so it has to reach it; the hosted instance satisfies that.
- **Local:** clone https://github.com/onc-healthit/onc-certification-g10-test-kit at tag `v8.1.0`, then run its `setup.sh` and `run.sh` (Docker) and open `http://localhost`.
  The URIs become `http://localhost/custom/...`, and the stack cannot fetch a JWKS on `localhost`, so the Bulk Data group needs the hosted instance or a tunnel.
  Terminology validation needs a UMLS key (the kit's README, "Terminology Support"); without it, binding checks are skipped.

Pick suite options **US Core 6.1.0**, **SMART App Launch 2.0.0**, **Bulk Data 2.0.0**.

### 2. Register the clients

Clients are Doorkeeper applications (`oauth_applications`). There is no admin screen; register them with a one-off runner on the app host, for example `bin/rails runner register_inferno_clients.rb`, with:

```ruby
# Backend Services client for the Multi-Patient API (works today).
Doorkeeper::Application.create!(
  name: "Inferno g10 bulk",
  uid: "inferno-g10-bulk",
  redirect_uri: "urn:ietf:wg:oauth:2.0:oob",
  confidential: true,
  jwks_uri: "https://inferno.healthit.gov/suites/custom/g10_certification/.well-known/jwks.json",
  scopes: "system/*.rs",
  organization_id: "<the deployment's organization id>"
)
```

- `uid` is the `client_id` Inferno uses as the assertion's `iss` and `sub`.
- `organization_id` must be set, and must be the same organization as every other backend client, or the token endpoint refuses (`client_not_bound_to_organization`, `multiple_organizations_unsupported`).
- Select **RS384** in Inferno: the token endpoint accepts RS384 only.
- `redirect_uri` is unused by Backend Services; the out-of-band value is what the engine's own tests register (`backend_services_controller_test.rb`).

The launch clients (groups 1, 2, 3, 9) are Doorkeeper applications too. The registration decides how each authenticates (`LaunchClient`):

```ruby
redirect = "https://inferno.healthit.gov/suites/custom/smart/redirect"
launch = "https://inferno.healthit.gov/suites/custom/smart/launch"
scopes = "launch launch/patient patient/*.rs user/*.rs"

# Confidential symmetric (groups 1, 2, 3): client_secret by Basic or in the body.
Doorkeeper::Application.create!(name: "Inferno g10 launch", uid: "inferno-g10-launch", secret: "<a long random secret>",
  redirect_uri: redirect, launch_uri: launch, scopes: scopes, confidential: true)

# Public (9.2): client_id and PKCE alone.
Doorkeeper::Application.create!(name: "Inferno g10 public", uid: "inferno-g10-public",
  redirect_uri: redirect, launch_uri: launch, scopes: scopes, confidential: false)

# Confidential asymmetric (9.12): a JWT signed with RS384 or ES384.
Doorkeeper::Application.create!(name: "Inferno g10 asymmetric", uid: "inferno-g10-asymmetric",
  redirect_uri: redirect, launch_uri: launch, scopes: scopes, confidential: true,
  jwks_uri: "https://inferno.healthit.gov/suites/custom/smart_stu2/.well-known/jwks.json")
```

- The person running the kit signs in at authorize with their own RPMS access and verify codes, and approves. What the app gets is what it asked for, within its registration, within that person's RPMS access.
- For the EHR launch (group 3), sign in to the engine, open `/lakeraven-ehr/smart/launch?patient=<DFN>&encounter=<visit IEN>`, and choose the Inferno app: it is sent to Inferno's launch URI with `iss` and `launch`.
- A launched token lives an hour at most, and ends when that person signs out or their session times out: run the groups that need it without signing out.

### 3. The inputs Inferno asks for

| Input | Value |
|---|---|
| FHIR endpoint (`url`) | `https://ehr.rpms.lakeraven.com/lakeraven-ehr` |
| Standalone / EHR / public / asymmetric client: `client_id`, `client_secret`, requested scopes | from step 2; Inferno pre-fills the default scopes |
| `expected_resources` (limited access) | default `patient, condition, observation` |
| `additional_patient_ids` | synthetic demo patients that together cover every must-support element |
| `implantable_device_codes` | blank until Device is served |
| Bulk `token_url` | `https://ehr.rpms.lakeraven.com/lakeraven-ehr/oauth/token` |
| Bulk `client_id`, encryption method | `inferno-g10-bulk`, RS384 |
| Bulk scope | `system/*.rs` (or `system/*.read`, translated) |
| Bulk `bulk_server_url`, `group_id`, `bulk_patient_ids_in_group` | blank until #216 serves Group export |
| `bulk_timeout`, `lines_to_validate` | defaults (180 s, 100) |
| Introspection endpoint and authorization header | blank until #842 |

### 4. What to expect today

Discovery, `/metadata`, the Backend Services token tests and the launch and authorization tests (groups 1, 3 and 9) should pass their authorization steps.
OpenID Connect (#841), refresh (#840) and introspection (#842) will fail where the kit asks for them, and Bulk Data reads answer 503 until a `system/` service account is wired (#844).
Run the whole suite once anyway, unchanged, and keep the report (JSON export) as the baseline under #261 and #404.
