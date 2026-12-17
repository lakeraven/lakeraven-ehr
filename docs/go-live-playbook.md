# Go-live playbook

A working plan for a clinic moving to Lakeraven EHR. The clinic team and the Lakeraven team
walk through it together, phase by phase, and tick the checklist at the end of each phase.

It covers two kinds of clinic:

- **Switching clinic.** You run another EHR today and are moving to Lakeraven EHR.
- **New clinic.** You are opening for the first time. Example: a clinic built with Small
  Ambulatory Program or Joint Venture Construction Program funding.

All names and identifiers in this document are synthetic. "Example Valley Clinic" and every
person, date and count in the examples are invented. Do not copy them into real records.

## How to use this playbook

Day 0 is the go-live date, **G**. Dates count back from G ("G-16 weeks") or forward ("G+30
days"). Fix G first, then back-plan.

Phases 2 and 3 apply to switching clinics only. A new clinic skips them and loses nothing:
no other phase depends on them.

Several capabilities are not built yet: migration, the interfaces (e-prescribing, labs,
clearinghouse, patient portal, immunization registry), rollback and export on exit. Each is marked `Not built yet`, with
its open issue where one exists. A question that needs an answer, not a build, is marked
`Open decision`. Treat an unbuilt capability as absent. The playbook gives the
fallback the clinic uses instead, and the clinic trains and drills that fallback.

### Open owner decisions

These are decisions a person makes: the owner, with counsel where named. The playbook does not
decide them. Until each is decided, the default is fail closed.

A no-go for one capability (for example prescribing on a paper fallback the state does not
allow, or immunization administration with no drilled reporting route) stops the whole go-live.
The one exception: both signers record in writing that the clinic goes live without offering
that capability at all, and patients are told.

An unanswered owner decision blocks go-live. The signers' exception does not apply to it. Only
the owner's written answer clears it. Until then, each decision below is a `no-go`.

- **42 CFR Part 2 handling.** `Open decision`. SUD labelling ([lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906)) and the Part 2
  boundary ([lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560)) are `Not built yet`, and counsel's answers ([lakeraven-ehr#534](https://github.com/lakeraven/lakeraven-ehr/issues/534))
  are an `Open decision`. Do not go live with a Part 2 program in Lakeraven EHR until it is
  decided. Part 2 records and services stay on the separate Part 2 record system (phase 4).
  Default: no-go.
- **Scope of the state e-prescribing mandate.** `Open decision`. Does the clinic's state require
  electronic prescribing for all prescriptions, not only controlled substances, and is a paper
  fallback lawful there? Do not go live with prescribing on the paper fallback until it is
  decided and any required waiver is in writing. Default: no-go.
- **Immunization registry interface.** `Open decision`. How are immunizations reported to the
  state registry while [lakeraven-ehr#1262](https://github.com/lakeraven/lakeraven-ehr/issues/1262) to [lakeraven-ehr#1268](https://github.com/lakeraven/lakeraven-ehr/issues/1268) are `Not built yet`? Do not go live with
  immunization administration until it is decided and the reporting route is drilled.
  Default: no-go.
- **Sign-in after a rollback.** `Owner decision`. After a rollback, no one signs in to Lakeraven
  EHR, not for lookups and not for anything else. Removing security keys cannot block in-clinic
  consent creation (it comes with the chart option lookups need) or RPMS notification delete
  and forward (it needs only patient read). Rollback inside the product
  ([lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134), `Not built yet`)
  is the dependency for allowing lookups. Default: no sign-in. The owner may relax the default
  only once #134 has landed. Until then the nightly paper copies are the only lookup source.

### Back-planned timeline

| When | What happens | Phase | Owner |
| --- | --- | --- | --- |
| G-16 weeks | Team named, go-live date fixed, baseline plan recorded (capture is the 7-day check) | 1. Plan | Project owner |
| G-16 weeks | Prior contract's notice period and renewal date found, before G is fixed (switching clinics only) | 1. Plan, 2. Exit the prior system | Project owner |
| G-14 weeks | Business associate agreement (BAA) executed | 4. Compliance | Project owner |
| G-14 weeks | Export formats, fees, timeline and write access confirmed in writing (switching clinics only) | 2. Exit the prior system | Billing lead |
| G-12 weeks | Migration scope written down (switching clinics only) | 3. Migrate | Clinical lead |
| G-12 weeks | Setup, configuration and interface work begin (new clinics: this is the whole build) | 1. Plan | IT contact |
| G-10 weeks | First test migration in a sandbox (switching clinics only) | 3. Migrate | IT contact |
| G-8 to G-6 weeks | Super-users trained | 5. Train | Clinical lead |
| G-6 weeks | Test migration signed off (switching clinics only) | 3. Migrate | Project owner |
| G-6 weeks | Termination notice sent, only after the migration run exists and a test migration has passed (switching clinics only) | 2. Exit the prior system | Project owner |
| G-6 weeks to G-1 week | Role-by-role training; make-up sessions until G-1 week | 5. Train | Super-users |
| G-2 weeks | Downtime drill run; interface fallbacks drilled | 6. Go-live readiness | Office manager |
| G-1 week | Training complete | 5. Train | Office manager |
| G-7 days | First readiness check; baseline captured (switching clinics only) | 6. Go-live readiness | Project owner |
| G-3 to G-1 days | Data freeze in the prior system, then final load, reconciliation, sample audit and sign-off, all finished before the go/no-go meeting (switching clinics only) | 3. Migrate | Project owner |
| G-24 hours | Second readiness check; go/no-go meeting | 6. Go-live readiness | Project owner |
| G | Morning check; go-live | 6. Go-live readiness | Project owner |
| G to G+2-4 weeks | Overlap, after G: prior system read-only for lookups (switching clinics only) | 2. Exit the prior system | IT contact |
| G+1 to G+30 days | Stabilize | 7. First 90 days | Clinical lead |
| G+31 to G+60 days | Optimize | 7. First 90 days | Clinical lead |
| G+61 to G+90 days | Measure and report | 7. First 90 days | Project owner |

Example Valley Clinic (about 12 staff) is the synthetic example: Dr. Avery Test is the clinical
lead, Jordan Sample the project owner, Casey Demo the billing lead, Riley Placeholder the IT contact.

## 1. Plan

**Applies to:** every clinic.
**Depends on:** nothing. This is the first phase.

### Name the team

Name one person for each seat before anything else. One person can hold two seats in a small
clinic. No seat stays empty.

| Seat | What this person does |
| --- | --- |
| Project owner | Owns the date and the plan. Makes the call when the team disagrees. Signs the go/no-go. |
| Clinical lead | Owns clinical workflow and safety. A provider. Signs the go/no-go. |
| Billing lead | Owns charge capture, claims and the clinic's billing route. |
| IT contact | Owns devices, network, accounts and interfaces. Is the clinic's single contact for the Lakeraven team. |
| Office manager | Owns the schedule reduction, the day sheets and the downtime forms. |
| Super-user, one per role group | The first person in each group to learn the system. Answers floor questions in the first 90 days. |

Role groups: providers, front desk, clinical staff (nurses, medical assistants), billing,
office manager, IT. A clinic staffed through the Community Health Aide Program (CHAP) adds community
health aides as a role group. The CHAP worker view is not built yet:
[lakeraven-ehr#175](https://github.com/lakeraven/lakeraven-ehr/issues/175) (`Not built yet`).
Plan CHAP workflows around the standard views until it ships.

### Choose the go-live date

Pick G with these rules:

- Away from busy season. Do not go live in your clinic's heaviest weeks (flu season, school
  physicals, grant reporting).
- Away from year-end. Do not go live inside the year-end billing close or the last weeks of the
  fiscal year.
- Not in a week with planned staff leave among the team above or the super-users.
- A Monday or Tuesday, so the whole team is in for the first week.
- Switching clinics: after checking the prior contract's notice period (phase 2). The contract
  must still run past G, the overlap and a slip buffer of at least 4 weeks after the overlap
  ends, or be extended in writing. Check this before G is fixed.

### Back-plan the milestones

Count back from G. These are the minimum windows:

| Window | Minimum | Notes |
| --- | --- | --- |
| Migration and testing | 6 weeks, before G | Switching clinics: migration, reconciliation and interface work. New clinics: setup and interface work only. |
| Training | Role training 4 to 6 weeks before G (G-6 to G-1 week, 5 weeks), plus super-user training before it (G-8 to G-6 weeks); 7 weeks reserved in all | Super-users G-8 to G-6 weeks, then each role group G-6 to G-1 week (5 weeks). |
| Overlap | 2 to 4 weeks, after G (G to G+2-4 weeks) | Switching clinics keep the prior system read-only for lookups. New clinics keep paper downtime forms ready from G to G+2-4 weeks. |

Role training runs G-6 to G-1 week (5 weeks), inside the 4-to-6-week window. Super-users train
before that, G-8 to G-6 weeks, so training as a whole spans G-8 to G-1 week (7 weeks).

If a window before G does not fit, move G. Do not shorten it. The overlap runs after G, so it
does not move G; it sets how long the prior contract must run.

### Capture the baseline

You cannot judge the first 90 days without a "before". The four measures:

- Charge capture: charges entered divided by visits completed.
- Days in AR: total accounts receivable divided by average daily charges.
- Charting time: average minutes per visit to finish the note.
- No-show rate: missed appointments divided by booked appointments.

**Switching clinic.** The baseline window is the three full months ending at G-7 days. Record
the plan at G-16 weeks and capture the numbers at the 7-day check (phase 6). Keep them where the
team can find them.

**New clinic.** No pre-go-live baseline exists. The first four weeks after go-live week become the
baseline (exclude go-live week, which is reduced and unrepresentative), and the days 61-90
comparison in phase 7 is against those weeks. Days in AR is not meaningful until claims have had
time to pay, so read it with care. Record this plan before go-live, and name who captures the
numbers.

### Checklist

#### Team

- [ ] Project owner named and has agreed in writing (Example: Jordan Sample).
- [ ] Clinical lead named and has agreed in writing.
- [ ] Billing lead named.
- [ ] IT contact named; the Lakeraven team has their contact route.
- [ ] One super-user named per role group (providers, front desk, clinical staff, billing, office manager, IT).

#### Date and windows

- [ ] Prior contract's notice period checked before G is fixed (switching clinics only).
- [ ] Go-live date G chosen, away from busy season and year-end billing close.
- [ ] At least 6 weeks reserved before G for migration and testing (switching clinics only); new clinics reserve 6 weeks for setup and interface work.
- [ ] Role training 4 to 6 weeks before G (G-6 to G-1 week, 5 weeks) reserved, plus super-user training before it (G-8 to G-6 weeks); 7 weeks reserved in all.
- [ ] 2 to 4 weeks reserved after G for the overlap (switching clinics only); new clinics have paper downtime forms ready from G to G+2-4 weeks.
- [ ] Payer enrollment: a new clinic is enrolled with its payers (for example Medicare, Medicaid and private payers) before G; claims for any payer without enrollment are held until enrollment is in place (new clinic).

#### Baseline

- [ ] Baseline plan recorded at G-16 weeks: the three full months ending at G-7 days (switching clinics only); the first four weeks after go-live week, with a named owner (new clinic).
- [ ] Baseline captured at the 7-day check for charge capture, days in AR, charting time and no-show rate (switching clinics only).

## 2. Exit the prior system

**Applies to:** switching clinics only. Not applicable to a new clinic.
**Depends on:** 1. Plan; 4. Compliance (BAA) before any export reaches Lakeraven; the notice waits
for phase 3's test migration.

Your contract with the current vendor sets the deadlines for this phase. Find them first. A
missed notice window can bind the clinic for another full term. Ending the contract too early is
just as bad: a no-go that moves G must never leave the clinic without a system.

### What to find and confirm

- **Termination notice.** How many days before the end of the term must you give notice, and in
  what form (certified letter, portal, email)? Write the last safe date on the project calendar. If it falls before a test migration can
  pass (certain while the migration run below is not built), get a written short-term or
  month-to-month extension before the last safe date. Without it, G cannot be fixed.
- **Timing of the notice.** Do not send the termination notice until the migration run exists
  ([lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336), `Not built yet`)
  and a test migration has passed. Set the termination effective date so it falls after the
  overlap ends, plus a slip buffer of at least 4 weeks in case G moves. If the contract cannot do
  that, get a written extension. Whenever a new G is set (after any no-go), re-check that the
  termination effective date is after the new G plus the overlap plus the buffer; if not, get a
  written extension before the new G is fixed.
- **Auto-renewal date.** Many contracts renew on their own. Find the date and put a reminder 30
  days ahead of it.
- **Export.** Which formats will the vendor give you, what do they charge, and how long do they
  take? Get all three in writing. A verbal answer is not enough.
- **Independent backup.** Ask for a full copy of your data, delivered to the clinic. Archive it
  in clinic-controlled storage for your state's retention period.
- **Read-only access, and write access.** The prior system is read-only during the overlap.
  Confirm the vendor keeps read-only access open through the overlap and confirm the date it
  ends. Rollback (phase 6) falls back to paper. The clinic can return to live use of the prior
  system only if the contract secures write access through the rollback window (G to G+90 days, or the overlap end, whichever
  the contract allows). Ask for that in
  writing. The rollback criteria and the go/no-go record whether it is secured.

- **Return or destruction of PHI.** Once the prior contract ends, get written confirmation that
  the prior vendor returned or destroyed the clinic's PHI, as its BAA requires. Ask for it only
  after the clinic's independent backup is verified.

### Suggested sequence

1. Project owner and billing lead read the contract and mark the dates (G-16 weeks).
2. Billing lead writes to the vendor asking for the export terms and write access (G-14 weeks).
3. Last, once the migration run exists and phase 3's test migration has passed, project owner
   sends the notice, with an effective date after the overlap plus the slip buffer (about G-6
   weeks).
4. IT contact receives the backup, verifies it opens, and archives a second copy.
5. IT contact confirms read-only access on a real login, not only in an email.
6. After the prior contract ends and the independent backup is verified, project owner gets the
   vendor's written confirmation that it returned or destroyed the clinic's PHI.

### Checklist

- [ ] Termination notice window found in the contract and the last safe date put on the calendar (switching clinics only).
- [ ] If the last safe date falls before a test migration can pass, a written short-term or month-to-month extension obtained before it; without it G is not fixed (switching clinics only).
- [ ] Auto-renewal date found and a reminder set 30 days ahead (switching clinics only).
- [ ] Export formats, fees and timeline confirmed in writing by the prior system's vendor (switching clinics only).
- [ ] Migration run exists ([lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336), `Not built yet`) and a test migration has passed, before any termination notice is sent (switching clinics only).
- [ ] Termination notice sent with an effective date after the overlap plus a slip buffer (at least 4 weeks), or a written extension obtained, and receipt confirmed (switching clinics only).
- [ ] Write access through G+90 days or the overlap end, whichever the contract allows, either secured in the contract or recorded as not available (switching clinics only).
- [ ] Independent backup of the full prior-system data received, verified to open, and archived in clinic-controlled storage (switching clinics only).
- [ ] Read-only access to the prior system confirmed through the overlap, with an end date, and tested with a real login (switching clinics only).
- [ ] A named person has access to the prior system for the whole overlap and knows how to look up an old chart (switching clinics only).
- [ ] Once the prior contract ends, written confirmation received that the prior vendor returned or destroyed the clinic's PHI, as its BAA requires, after the independent backup was verified (switching clinics only).

## 3. Migrate

**Applies to:** switching clinics only. Not applicable to a new clinic.
**Depends on:** 1. Plan, 2. Exit the prior system (scope and export terms), 4. Compliance (BAA executed).

This phase moves patient records from the prior system into Lakeraven EHR. The BAA (phase 4)
comes first: no real chart goes anywhere, not even into a sandbox, before it is executed.

> **Not ready for cutover.** The data migration run (extract, load into RPMS, reconcile; a
> rollback marks the loaded records entered-in-error) is not built yet:
> [lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336) (`Not built yet`).
> Until it ships, a migration is not ready for cutover. Fail closed: no switching clinic goes
> live on migrated data until the run exists and the test migration below has passed on it.
> The design is decided in
> [ADR 0021](adr/0021-a-source-neutral-migration-run-lives-in-the-engine.md). That ADR is a
> document, not a capability.

### Write the scope down

Write these decisions on one page; the clinical lead and billing lead initial it:

- **Active patients.** Who counts as active? Example: seen in the last 36 months.
- **Inactive cutoff.** What happens to patients past the cutoff? Example: stay in the archive
  from phase 2, and are pulled in on request.
- **Documents.** Which documents move: scanned images, outside reports, letters, consent forms?
  Which stay in the archive?
- **Balance forward.** How are open patient balances carried over? State a single cutover date
  and have billing agree the balance total to the ledger.
- **Outside Part 2 material.** The clinical lead screens migrated documents for outside Part 2
  material, for example outside substance use disorder reports carrying a redisclosure notice,
  and keeps it out of the load. It is counted in the "excluded" row and stays in the archive.
- **Part 2 records.** Not migrated (phase 4). Identify them in the prior system by the clinic's
  Part 2 program or clinic codes, have the clinical lead review the list, and count them as an
  "excluded" row in the reconciliation table.

### Test migration

Run at least one test migration in a sandbox (a copy that touches no live record) before the
final load. Run a second if the first finds problems.

For each test run:

1. Reconcile counts per data type. Count patients, problems, allergies, medications,
   immunizations, appointments, documents and balances in the source and in the sandbox. Every
   count either matches or has a written explanation.
2. Run a sample audit. Pick 25 charts, five per provider where possible, including at least
   five complex ones. A clinician compares each against the prior system line by line.
3. Record every difference, who fixed it, and whether the fix needs a re-run.

| Data type | Source count | Loaded count | Difference explained |
| --- | --- | --- | --- |
| Active patients | Example: 4,200 | Example: 4,200 | None |
| Documents | Example: 18,350 | Example: 18,350 | None |
| Open balances | Example: 612 | Example: 612 | None |
| Part 2 records | Example: 140 | Example: 0 | Excluded by design; list reviewed by the clinical lead |

### Cutover: data freeze and final load

The final load moves the real data, so it gets its own checks.

1. **Data freeze.** At a stated time the prior system stops taking new entries. Staff work on
   paper from then until the final load is signed off. Keep the freeze as short as possible.
2. **Final load.** Run the final load between G-3 and G-1 days. It is finished and signed off by
   the go/no-go meeting at G-24 hours.
3. **Reconcile and audit.** Repeat the count reconciliation and a fresh 25-chart sample audit on
   the final load.
4. **Sign-off on the final load.** Sign off on the final load, not on the test migration.
   After a "go" decision, entries made on paper during the freeze are keyed into Lakeraven EHR and checked.

If the final load fails its reconciliation or audit, or any no-go is called at the meeting once
the data freeze has started, the clinic is not ready for cutover. Lift the data freeze and key
the paper entries made during the freeze into the prior system. The prior system stays the system
of record, the loaded data in Lakeraven EHR is not used, and the final load is re-run before the
new G. Marking the unused loaded records entered-in-error depends on
[lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336) (`Not built yet`).
Freeze-period entries are keyed into Lakeraven EHR only after a "go" decision. Re-check the
termination effective date against the new G (phase 2).

### Sign-off

The clinical lead signs off clinical data. The billing lead signs off balances. The project owner
signs off the migration as a whole. Nobody signs on a count that has an unexplained difference.
Two sign-offs are recorded: the test migration, and the final load.

### Checklist

- [ ] Migration scope written down: active patients, inactive cutoff, documents, balance forward, initialed by the clinical lead and billing lead (switching clinics only).
- [ ] BAA executed before any real chart goes into a sandbox (switching clinics only).
- [ ] Data migration run is available to the clinic: [lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336) (`Not built yet`). Until then the migration is not ready for cutover.
- [ ] At least one test migration run in a sandbox (switching clinics only).
- [ ] Test migration counts reconciled per data type, every difference explained in writing (switching clinics only).
- [ ] Test migration sample audit of at least 25 charts done by a clinician, differences logged and fixed (switching clinics only).
- [ ] Test migration signed off (about G-6 weeks) by the clinical lead, billing lead and project owner (switching clinics only).
- [ ] Part 2 records identified by the clinic's Part 2 codes, reviewed by the clinical lead and counted as "excluded" in the reconciliation (switching clinics only).
- [ ] Migrated documents screened by the clinical lead for outside Part 2 material (for example outside substance use disorder reports carrying a redisclosure notice), kept out of the load, counted as "excluded" and left in the archive (switching clinics only).
- [ ] Data freeze time announced and paper forms ready for the freeze (switching clinics only).
- [ ] Final load run between G-3 and G-1 days, finished and signed off before the go/no-go meeting (switching clinics only).
- [ ] Final load reconciled and sample-audited; balance forward agreed to the prior system's ledger by the billing lead (switching clinics only).
- [ ] Final load signed off by the clinical lead, billing lead and project owner (switching clinics only).
- [ ] After a "go" decision, entries made on paper during the freeze keyed into Lakeraven EHR and checked; after any no-go, the freeze lifted, entries keyed into the prior system, and the final load re-run before the new G (switching clinics only).

## 4. Compliance

**Applies to:** every clinic.
**Depends on:** 1. Plan.

Privacy and security steps that must be done before patient data goes anywhere.

### Rules

- **BAA first.** A business associate agreement between the clinic and Lakeraven is executed
  before any patient data moves, including test data copied from real charts. No exceptions.
  This is a signed-paper step, not a product feature. Keep the signed copy in the project folder
  and note the date. For the pilot clinic, the BAA must also be executed and confirmed on
  [lakeraven-ehr#961](https://github.com/lakeraven/lakeraven-ehr/issues/961) (`Open decision`)
  before the pilot's go/no-go closes.
- **Subcontractor BAAs.** Ask Lakeraven for the list of its subcontractors (subprocessors) that
  handle protected health information. Confirm each one has a BAA with Lakeraven, and file the list.
- **Named, minimal access list.** For a migration, write down each person who may touch the data
  and only the access they need. Remove them when the migration is done. (Switching clinics
  only.)
- **Audit trail from the old system.** Export the audit trail from the prior system so that
  access history before go-live is preserved. (Switching clinics only.)
- **Encryption.** Confirm encryption in transit and at rest with the Lakeraven team, and note
  who confirmed it and when. This covers the app, the interfaces, and any backup you hold.
- **42 CFR Part 2.** Part 2 records (substance use disorder program records) have their own
  consent and redisclosure rules. SUD labelling
  ([lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906)) and the Part 2
  boundary ([lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560)) are
  `Not built yet`, and counsel's answers
  ([lakeraven-ehr#534](https://github.com/lakeraven/lakeraven-ehr/issues/534)) are an
  `Open decision`. A clinic that runs a Part 2 program, new or switching, is a no-go for keeping
  Part 2 program records in Lakeraven EHR until labelling and the boundary ship and counsel's
  answers are in. Until then those records stay on a separate, writable Part 2 record system. For a switching
  clinic, it is not the prior EHR being retired. For every clinic, it stays available for the
  life of the Part 2 program. A switching
  clinic whose Part 2 records live in the prior EHR stands one up, and moves those records to it,
  before G. A new clinic that runs a Part 2 program has one before G. Without it, the clinic's
  Part 2 program is a no-go. Counsel signs off the arrangement in writing. A migration into
  Lakeraven EHR never moves them (phase 3).
- **Outside Part 2 material received after G.** Outside Part 2 material received after go-live
  (for example an outside substance use disorder treatment report carrying a redisclosure
  notice, by fax, referral or electronic document) is not filed or scanned into Lakeraven EHR
  while SUD labelling ([lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906),
  `Not built yet`) and the Part 2 boundary
  ([lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560), `Not built yet`)
  are `Not built yet`. It goes to the separate Part 2 record system, or to a locked paper file
  held by the clinical lead if the clinic has no Part 2 system. Staff who receive records are
  trained to recognise the notice.
- **Part 2 services off the schedule and chart.** While the Part 2 boundary is not built, Part 2
  program services are not scheduled or charted in Lakeraven EHR. They are scheduled and charted
  on the separate Part 2 record system.
- **BAAs with other parties.** Every outside party the clinic sends PHI to for this go-live needs
  a BAA too, for example a billing service used as the claims route, or a vendor storing the
  backup. Not only Lakeraven and its subcontractors.
- **Risk analysis.** Update the HIPAA Security Rule risk analysis for the new system before
  go-live (45 CFR 164.308(a)(1)).
- **Second factor.** Whether users need a second factor at go-live is an
  `Open decision`: [lakeraven-ehr#1218](https://github.com/lakeraven/lakeraven-ehr/issues/1218). Single sign-on and
  multi-factor login are [lakeraven-ehr#531](https://github.com/lakeraven/lakeraven-ehr/issues/531)
  (`Not built yet`). Record the decision before the go/no-go meeting. DEA rules require
  two-factor authentication for electronic prescribing of controlled substances. That is not
  available, because e-prescribing is not built (phase 6).

### Checklist

- [ ] BAA between the clinic and Lakeraven executed before any patient data moves, signed copy and date filed in the project folder; for the pilot clinic, also confirmed on [lakeraven-ehr#961](https://github.com/lakeraven/lakeraven-ehr/issues/961) (`Open decision`) before the pilot's go/no-go closes.
- [ ] List of Lakeraven's subcontractors that handle protected health information received, and a BAA confirmed for each.
- [ ] Named, minimal migration access list written, with each person's access and an end date (switching clinics only).
- [ ] Audit trail exported from the old system and stored with the backup (switching clinics only).
- [ ] BAA in place with every outside party the clinic sends PHI to for this go-live (for example a billing service or a vendor storing the backup).
- [ ] HIPAA Security Rule risk analysis updated for the new system before go-live (45 CFR 164.308(a)(1)).
- [ ] Encryption in transit and at rest confirmed with the Lakeraven team, with the name and date of the person who confirmed it.
- [ ] Clinic runs no Part 2 program, or its Part 2 program records are on a separate, writable Part 2 record system (for a switching clinic, not the prior EHR being retired; for every clinic, available for the life of the Part 2 program; stood up before G) with counsel's written sign-off, until labelling ([lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906), `Not built yet`), the boundary ([lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560), `Not built yet`) and counsel's answers ([lakeraven-ehr#534](https://github.com/lakeraven/lakeraven-ehr/issues/534), `Open decision`) are in (every clinic).
- [ ] Outside Part 2 material received after G (for example an outside substance use disorder report carrying a redisclosure notice, by fax, referral or electronic document) is not filed or scanned into Lakeraven EHR: it goes to the separate Part 2 record system, or to a locked paper file held by the clinical lead; staff who receive records trained to recognise the notice; labelling ([lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906), `Not built yet`) and the boundary ([lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560), `Not built yet`) are not built (every clinic).
- [ ] Second-factor decision recorded in writing (`Open decision`): [lakeraven-ehr#1218](https://github.com/lakeraven/lakeraven-ehr/issues/1218). SSO and MFA are [lakeraven-ehr#531](https://github.com/lakeraven/lakeraven-ehr/issues/531) (`Not built yet`), so a decision that requires a second factor is not satisfied until one is in place.
- [ ] Controlled substances will not be e-prescribed; they go through the clinic's defined prescribing fallback (phase 6).
- [ ] Every staff member has a personal login; no shared logins.

## 5. Train

**Applies to:** every clinic.
**Depends on:** 1. Plan.

Plan training role by role. Super-users are trained first (G-8 to G-6 weeks), then each role
group (G-6 to G-1 week), with the super-user in the room. Train the fallback, not the unbuilt feature (phase 6).

### Training plan

| Role group | Format | Hours | Focus |
| --- | --- | --- | --- |
| Super-users (one per group) | Small-group workshop with the Lakeraven team, then practice | 12 | The whole system for their group, how to teach it, and how to log an issue. Trained first. |
| Providers | Instructor-led sessions, then practice in a training chart | 6 | Charting, orders, results. The clinic's defined prescribing fallback and paper lab requisitions, not e-prescribing or lab orders in the system. |
| Front desk | Instructor-led, then scheduling practice | 5 | Registration, scheduling, check-in, insurance, payments, downtime forms. |
| Clinical staff | Instructor-led, then shadowing the super-user | 6 | Rooming, vitals, immunizations, medication lists, orders, filing paper lab results. |
| Billing | Instructor-led, then claim practice | 6 | Charge capture, balances, remittances, and the clinic's defined billing route for claims. |
| Community health aides (CHAP clinics only) | Instructor-led on the standard views, then practice | 6 | Standard views only, since the CHAP worker view ([lakeraven-ehr#175](https://github.com/lakeraven/lakeraven-ehr/issues/175), `Not built yet`) is not built. Train the fallback, not the unbuilt view. |
| Office manager | Instructor-led | 4 | Reports, staff accounts, schedules, the issue log. |
| IT | Hands-on with the Lakeraven team | 6 | Accounts, devices, network, monitoring, the downtime process. |

### How to run it

- Train in the clinic's own workflows, using synthetic patients. Never train on a real chart.
- Hold a short skills check at the end. Anyone who cannot finish the core tasks gets more
  time before G.
- All training is complete by G-1 week. Make-up sessions run until then.
- Run the downtime drill and the interface fallback drills during training (phase 6).
- Telehealth is not built yet:
  [lakeraven-ehr#176](https://github.com/lakeraven/lakeraven-ehr/issues/176)
  (`Not built yet`). Do not train on it or promise it to patients.

### Checklist

- [ ] Training plan written, one row per role group, with format and hours.
- [ ] Training calendar booked: super-users G-8 to G-6 weeks, role training G-6 to G-1 week (5 weeks), all of it complete by G-1 week.
- [ ] Super-users trained first and passed a skills check.
- [ ] Synthetic training patients loaded; no real chart used for training.
- [ ] Providers trained, including the clinic's defined prescribing fallback and paper lab requisitions, with hours logged per person.
- [ ] Front desk trained, including downtime forms.
- [ ] Clinical staff trained, including filing paper lab results.
- [ ] Billing trained on the clinic's defined billing route for claims.
- [ ] Office manager trained on reports and staff accounts.
- [ ] IT trained on accounts, devices and the downtime process.
- [ ] Anyone who missed a session has completed a make-up session by G-1 week.
- [ ] Staff who receive records (front desk, referrals, medical records) trained to recognise a redisclosure notice and route outside Part 2 material to the separate Part 2 record system or the locked paper file (phase 4).
- [ ] Every staff member who will use the system is trained: this checklist is complete before the go/no-go meeting.
- [ ] Training for migrated-data differences included for charts that look different from the old system (switching clinics only).

## 6. Go-live readiness

**Applies to:** every clinic.
**Depends on:** 1. Plan, 4. Compliance, 5. Train.

The readiness check runs 7 days before, 24 hours before, and the morning of go-live. The
go/no-go meeting follows the second.

### Reduce the schedule

Cut appointment volume by 25 to 40 percent for go-live week. Tell patients early. Keep the open
slots for same-week urgent visits. Return to the normal schedule when the issue log is quiet,
not on a fixed date.

### Interfaces and fallbacks

None of the five interfaces below is built. For each, the clinic uses a fallback until it ships.
An interface is ready when either of these is true:

- it passes a live test on a real connection, not a mock; or
- its written fallback is in place and has been drilled.

A switching clinic confirms its current route does not run through the prior EHR being made
read-only (if it does, it needs a new route). A new clinic defines its own. An interface with no live test on a
real connection and no defined, drilled fallback is a no-go.

Never tick an interface as verified against a mock adapter. A test that passes against a mock
proves nothing about the real connection.

- **E-prescribing.** `Not built yet`: the e-prescribing gateway is
  [lakeraven-ehr#708](https://github.com/lakeraven/lakeraven-ehr/issues/708) and pharmacy-network
  certification is [lakeraven-ehr#405](https://github.com/lakeraven/lakeraven-ehr/issues/405).
  Today there is only a mock adapter and a not-configured adapter. Fallback: a switching clinic
  confirms its current prescribing route does not run through the prior EHR; a new clinic defines
  its own written prescribing fallback before go-live. Schedule II: federal rules allow phoned or
  faxed Schedule II prescriptions only in narrow exceptions, so Schedule II goes on a signed paper
  prescription unless the pharmacy and counsel confirm an exception. Other controlled substances
  follow federal and state rules for the route. Before go-live, check whether the clinic's state
  requires controlled substance prescriptions to be electronic, and whether the CMS Part D EPCS
  requirement applies to its prescribers; where it does, obtain the waiver or exception in
  writing. DEA two-factor rules cannot be met in the product. Some states require electronic
  prescribing for all prescriptions, not only controlled substances. Where the state mandate
  covers the clinic's prescriptions and there is no written waiver or exception, the paper
  fallback is not lawful and prescribing on it is a no-go. No screen in Lakeraven EHR signs or sends a
  prescription today, so staff cannot send one from it. The prescribing fallback is the only
  route. A signed order is not a sent prescription: the product marks a signed order active even
  when sending fails. Tell staff that an active order in Lakeraven EHR never means a prescription
  reached a pharmacy. The fallback prescription is the one the patient gets. Before go-live, the
  Lakeraven team confirms in writing, from the production host, that the e-prescribing adapter
  resolves to the not-configured mode: the server runs in production, and `EPRESCRIBING_MODE` is
  unset or set to `not_configured`. Any other value (for example `mock`) is a no-go. A
  confirmation that does not show both is a no-go. Nothing seen does not count as checked. The
  mock adapter reports "transmitted" without sending anything. The not-configured adapter fails
  every send with "E-prescribing is not configured on this server", so the prescription is not
  sent. If a signing screen ships before go-live, sign a test order on a synthetic patient in a
  non-clinical test chart. It must report that it was not sent ("E-prescribing is not configured
  on this server"). A test order that reports "transmitted" is a no-go. Discontinue the test
  order, and do not use the synthetic test chart for care.
- **Labs.** `Not built yet`: results reach RPMS only when they match an open order
  ([lakeraven-ehr#1273](https://github.com/lakeraven/lakeraven-ehr/issues/1273)); integration-engine
  channels carry reference-lab orders and results
  ([lakeraven-ehr#1274](https://github.com/lakeraven/lakeraven-ehr/issues/1274)); a reference lab
  validates a site's interface before live orders
  ([lakeraven-ehr#1275](https://github.com/lakeraven/lakeraven-ehr/issues/1275)).
  Fallback: paper requisitions, with results filed by hand in the chart. Keep a log of pending
  paper lab orders and check it daily. Agree a phoned critical-value protocol with the reference
  lab.
- **Clearinghouse (claim submission).** `Not built yet`. No issue tracks it. Fallback: a
  switching clinic confirms its current claims route does not run through the prior EHR; a new
  clinic defines its own billing route (for example, a billing service's own submission) before
  go-live.
- **Patient portal.** `Not built yet`: view, download and transmit is
  [lakeraven-ehr#225](https://github.com/lakeraven/lakeraven-ehr/issues/225). Fallback: the
  portal is not offered to patients. Do not announce it.
- **Immunization registry.** `Not built yet`: [lakeraven-ehr#1262](https://github.com/lakeraven/lakeraven-ehr/issues/1262), [lakeraven-ehr#1263](https://github.com/lakeraven/lakeraven-ehr/issues/1263),
  [lakeraven-ehr#1264](https://github.com/lakeraven/lakeraven-ehr/issues/1264), [lakeraven-ehr#1265](https://github.com/lakeraven/lakeraven-ehr/issues/1265), [lakeraven-ehr#1266](https://github.com/lakeraven/lakeraven-ehr/issues/1266),
  [lakeraven-ehr#1267](https://github.com/lakeraven/lakeraven-ehr/issues/1267) and [lakeraven-ehr#1268](https://github.com/lakeraven/lakeraven-ehr/issues/1268). Today immunization exchange runs only against
  a mock adapter. Fallback: the clinic's own written, drilled reporting route (for example, entry
  in the state registry's own web portal by a named person, on a stated schedule). The choice of
  route is an open owner decision (see How to use). The registry service falls back to a mock
  adapter in every environment, production included. The mock reports success without sending
  and can return made-up history. No registry result shown in Lakeraven EHR counts as reported
  or as history.

Public-health reporting is not a sixth interface. Electronic lab reporting and electronic case
reporting to public health are not offered by Lakeraven EHR at go-live (only mock adapters
exist in code). The clinic keeps its current reportable-condition route, or a new clinic
defines one, before go-live.

### Downtime drill

Run a downtime drill at least once before G, ideally at G-2 weeks. The read-only snapshot of
the day's patients for when RPMS is down is not built yet:
[lakeraven-ehr#915](https://github.com/lakeraven/lakeraven-ehr/issues/915)
(`Not built yet`). Until it is built, the drill runs on paper downtime forms: a printed day
sheet, blank encounter forms, a paper prescription log, and a way to enter paper records after
the outage. Every evening for the whole rollback window (G to G+90 days), unless the nightly copies are paused or re-pointed after a rollback, print or copy by hand the next
day's day sheet (appointments) plus each booked patient's allergy, medication and problem lists,
so paper care has clinical data if Lakeraven EHR cannot be reached. No print or "list entries
since G" feature in Lakeraven EHR is verified. Use the browser's print of the schedule and chart
screens, or copy by hand, and drill the evening routine before G. Drill the interface fallbacks
in the same session. Drill the rollback write block (see Rollback criteria), including ending open
sessions and revoking tokens, on a training account in the same session.

If Lakeraven EHR cannot be reached in the evening and the copy cannot be made, keep the
previous night's copy in use and log the gap. Anything not on paper is unknown. Ask the patient, and
confirm allergies and current medications with the patient before any medication is given. Never
record or assume "no known allergies" from a missing list.

The nightly copies hold PHI. Keep them in a locked drawer or cabinet at the front desk or
nurses' station. Shred a copy only when a newer copy has replaced it and every entry written on it
has been keyed in or filed in the paper record. They never leave the clinic.

### Go/no-go criteria

The team goes live only if every item below is true. If one is false, the answer is no-go and
the team picks a new date. A no-go that moves G must not leave a switching clinic without a
system (phase 2).

A no-go for one capability (for example prescribing on a paper fallback the state does not
allow, or immunization administration with no drilled reporting route) stops the whole go-live,
unless both signers record in writing that the clinic goes live without offering that
capability at all, and patients are told.

- Every staff member who will use the system is trained (phase 5 checklist complete).
- Every named user logs in on their own device and sees only what their role allows.
- Devices and network checks pass (7-day and 24-hour checklists).
- Each interface either passes a live test on a real connection, not a mock, or has its written
  fallback defined, in place and drilled. None is counted as verified against a mock adapter. An
  interface with no live test on a real connection and no defined, drilled fallback is a no-go.
- The BAA is executed and every item on the compliance checklist is complete, including the
  subcontractor BAAs.
- Part 2: a clinic that runs a Part 2 program is a no-go for keeping Part 2 program records in
  Lakeraven EHR until SUD labelling and the Part 2 boundary ship and counsel's answers are in
  (phase 4). Those records need a separate, writable Part 2 record system. For a switching clinic, it is
  not the prior EHR being retired. For every clinic, it stays available for the life of the Part
  2 program. Outside Part 2 material received after G is not filed in Lakeraven EHR (phase 4). A switching clinic whose
  Part 2 records live in the prior EHR stands one up, and moves those records to it, before G. A
  new clinic that runs a Part 2 program has one before G. Without it, the Part 2 program is a
  no-go. Counsel signs off the arrangement.
- Controlled substances: the state's electronic-prescribing mandate is checked, and any waiver or
  exception the state mandate or the CMS Part D EPCS requirement calls for is in writing.
  Controlled substance prescribing with no lawful route (state mandate unchecked, or a required
  waiver missing) is a no-go.
- E-prescribing mode: the Lakeraven team has confirmed in writing, from the production host,
  that the server runs in production and `EPRESCRIBING_MODE` is unset or `not_configured` (the
  not-configured mode, not the mock adapter). Any other value, or a confirmation that does not
  show both, is a no-go. If a signing screen ships before go-live, a test order on a synthetic
  patient that reports "transmitted" instead of "not sent" is a no-go.
- All prescriptions: the owner's recorded decision on the scope of the state e-prescribing
  mandate is in writing before the meeting (see Open owner decisions). A clinic's own reading of
  the mandate does not replace it. An unchecked state mandate scope is a no-go. Where the
  mandate requires electronic prescribing for all prescriptions, not only controlled
  substances, and there is no written waiver or exception, the paper fallback is not lawful.
  Prescribing on it is a no-go. With the scope undecided, the answer is no-go.
- Immunization registry decision: the owner's recorded decision on the reporting route is in
  writing before the meeting, and the route is drilled. With it undecided, the answer is no-go.
- Part 2 decision: counsel's answers and the owner's decision are recorded in writing before the
  meeting. With it undecided, the answer is no-go.
- Owner decisions: an unanswered owner decision is a no-go. Only the owner's written answer
  clears it. The signers' exception does not apply to it.
- Public-health reporting: the clinic's reportable-condition route to public health (the current
  route for a switching clinic, a defined one for a new clinic) is confirmed in writing before the
  meeting. Public-health reporting not confirmed is a no-go. The signers' exception does not apply
  to it.
- Rollback write block: the Lakeraven team has confirmed in writing the write block for a
  rollback: removing charting, ordering and note-writing security keys, ending every open session,
  revoking every issued access token, and blocking each write path on the write-block list. There
  are no read-only lookups after a rollback until
  [lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134) (`Not built yet`).
  The team also names who does it. No written confirmation is a no-go.
- The second factor decision is recorded. An unrecorded decision is a no-go. If the decision
  requires a second factor that is not in place, that is a no-go.
- The downtime drill was run and the clinic can work on paper.
- The rollback criteria below are agreed and written down.
- For switching clinics: the final load is signed off (not only the test migration), and the
  prior system is confirmed available read-only for the overlap. Until the migration run exists,
  this is a no-go. The go/no-go records whether write access to the prior system was secured.
- Baseline captured (switching clinics only) or baseline plan recorded (new clinic).

**Signed off by:** the project owner and the clinical lead, in the go/no-go meeting. The billing
lead and IT contact attend and each state any open concern before the sign-off.

### Rollback criteria

Rollback means the clinic stops using Lakeraven EHR for care and works on paper downtime
procedures. This is the fallback for every clinic. Rollback inside the product is
[lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134)
(`Not built yet`), so the team does not plan on it.

A switching clinic's prior system is only read-only during the overlap. It is open for lookups
and nothing else. The clinic returns to live use of the prior system only if its contract secures
write access through the rollback window (phase 2). The switching clinic's rollback criteria state
whether that write access was secured, and the go/no-go records it.

The rollback window runs from G to G+90 days. After it, outages follow the clinic's normal
downtime procedures.

Agree these terms at the go/no-go meeting and write them down:

- **Triggers.** Roll back if any of these is true: a patient-safety event traced to the system;
  the schedule or charting cannot be used for the clinic's core visits; a required interface
  fallback fails; or the project owner and clinical lead agree the clinic cannot continue.
- **When.** The triggers apply at any time from G to G+90 days, during the overlap and after the
  overlap. After the overlap ends, rollback is still to paper. The decision is made as soon as a trigger fires. There
  is no cutoff hour.
- **Default.** Once a trigger fires, the default is rollback. The clinic continues only if both
  signers record a written reason to continue. A patient-safety trigger allows no continuing.
- **Rollback time.** Staff stop using the affected function at once, and the full move to paper
  is within 4 hours of the call.
- **Who decides.** On a patient-safety trigger, either the project owner or the clinical lead
  (or a named deputy for either) may call rollback alone. Name both deputies at the meeting, so a
  call can be made when both signers are away. Paper forms are at every station. For any other trigger, the two decide
  together.
- **Records charted since go-live.** After a rollback there is no new charting, and no one signs in
  to Lakeraven EHR, not for lookups and not for anything else, until
  [lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134) (`Not built yet`)
  provides a write block that covers consent creation and notification delete and forward. The
  nightly paper copies are the only lookup source. Clinicians reach what was charted since G
  through the nightly paper copies. A nightly copy that is missing or cannot be read is escalated
  to the IT contact and the Lakeraven team the same day, and the data is treated as unknown. Each
  day the Lakeraven team reports the entries made after the rollback (from RPMS and Lakeraven
  EHR's own database), and the super-users copy each reported entry to the paper record without
  signing in.
  Finding nothing after the rollback means `cannot confirm`, not that nothing was written. The
  check passes only on a positive count: the Lakeraven team takes a count of entries made after
  the rollback from the source (RPMS) and from Lakeraven EHR's own database, and the super-users
  compare it against the paper record. They do not sign in. A positive count is a count actually
  taken and reported, zero included, not the absence of findings. PHQ-9 and GAD-7 screenings,
  in-clinic signed consents and C-CDA import reconciliation sessions are stored in Lakeraven EHR's
  own database, not in RPMS, so a count of RPMS alone cannot see them. A count that cannot be
  taken or does not reconcile is `cannot confirm`, is escalated to the IT contact and the
  Lakeraven team the same day, and the data is treated as unknown. Accounts are not disabled and
  the clinic's Lakeraven agreement is not ended, because export on exit is not built yet
  ([lakeraven-ehr#503](https://github.com/lakeraven/lakeraven-ehr/issues/503), [lakeraven-ehr#229](https://github.com/lakeraven/lakeraven-ehr/issues/229), `Not built yet`). The last good
  paper copy plus the paper entries since is the record. Anything
  charted on the day of the rollback is re-written on paper by the clinician who charted it.
  Nothing is carried back electronically.
- **Write block.** The write block closes every write path, not only charting, because it stops
  writes from open sessions and API clients. The Lakeraven team blocks and confirms each one:
  charting (notes, problems, allergies, vitals, immunizations),
  orders, scheduling, registration and demographics, consents, C-CDA import, screenings (granted
  by the behavioral-health keys, not the charting keys), chief complaints, allergy reviews,
  referrals, RPMS notifications (delete and forward), measure import, and SMART apps or
  API clients (including backend-services clients) holding write scopes. Removing keys cannot
  block in-clinic consent creation or RPMS notification delete and forward: consent create comes
  with the same chart option lookups need, and notification delete and forward needs only patient
  read. That is why no one signs in. The Lakeraven team checks this list against the app's full list of
  write routes. A path not on this list is not assumed blocked. Security keys are copied
  into a browser session at sign-on, and a session lasts up to 12 hours. Removing keys does not
  stop a session already open. So the team ends every open session, and revokes every issued
  access token, before the write block is confirmed. A write path the team cannot confirm blocked
  means no rollback sign-off, and staff keep charting on paper. Until rollback sign-off, nobody uses
  Lakeraven EHR, not even for lookups. After rollback sign-off, no one
  signs in to Lakeraven EHR at all. The nightly paper copies are the record, and missing data is
  unknown. The Lakeraven team confirms the rollback write block in writing before go-live, and
  names who does it. A test login per role group is a go-live check (the drill and the
  pre-go-live confirmation), not part of a rollback.
- **Copies after a rollback.** After a rollback the nightly copies stop being refreshed from
  Lakeraven EHR. On a rollback, the IT contact pauses the nightly copies from Lakeraven EHR, or
  re-points them to the prior system where write access was secured. The staff who make the evening copies
  (the office manager names them) stop that same evening. The project owner's check runs the same
  evening of the rollback, and the check is recorded in the issue log.
  The paper chart (the last copy plus every paper entry since) is the record.
  Paper entries made after a rollback are keyed into the prior system if write access was
  secured, or into Lakeraven EHR at a new G, by the clinician or a named person, and checked.

### Checklist

#### 7 days before

- [ ] Every user in every role group logs in successfully on their own device.
- [ ] Every staff member who will use the system is trained (phase 5 checklist complete).
- [ ] Devices work: workstations, printers, scanners, card readers and tablets tested in each room.
- [ ] Network and internet failover tested.
- [ ] E-prescribing: live test passed on a real connection, or the written fallback in place and drilled (a switching clinic's current route confirmed not to run through the prior EHR; a new clinic's own route; Schedule II on signed paper unless the pharmacy and counsel confirm an exception); not verified against a mock: [lakeraven-ehr#708](https://github.com/lakeraven/lakeraven-ehr/issues/708), [lakeraven-ehr#405](https://github.com/lakeraven/lakeraven-ehr/issues/405) (`Not built yet`).
- [ ] E-prescribing mode: the Lakeraven team confirms in writing, from the production host, that the server runs in production and `EPRESCRIBING_MODE` is unset or `not_configured` (the not-configured mode, not the mock adapter); any other value, or a confirmation that does not show both, is a no-go; staff told an active order never means a prescription reached a pharmacy; if a signing screen ships, a test order on a synthetic patient in a non-clinical test chart must show "not sent" (a test order that shows "transmitted" is a no-go, and it is discontinued).
- [ ] Labs: live test passed on a real connection, or paper requisitions, hand-filed results, a daily-checked log of pending paper lab orders and a phoned critical-value protocol with the reference lab in place and drilled as the fallback: [lakeraven-ehr#1273](https://github.com/lakeraven/lakeraven-ehr/issues/1273), [lakeraven-ehr#1274](https://github.com/lakeraven/lakeraven-ehr/issues/1274), [lakeraven-ehr#1275](https://github.com/lakeraven/lakeraven-ehr/issues/1275) (`Not built yet`).
- [ ] Controlled substances and all prescriptions: the state electronic-prescribing mandate checked for both, and any waiver or exception (including for the CMS Part D EPCS requirement) obtained in writing; an unchecked scope is a no-go.
- [ ] Immunization registry: live test passed on a real connection, or the clinic's written reporting route in place and drilled: [lakeraven-ehr#1262](https://github.com/lakeraven/lakeraven-ehr/issues/1262) to [lakeraven-ehr#1268](https://github.com/lakeraven/lakeraven-ehr/issues/1268) (`Not built yet`).
- [ ] Clearinghouse (`Not built yet`, no issue): the billing route in place and drilled (a switching clinic's current route confirmed not to run through the prior EHR; a new clinic's own route).
- [ ] Patient portal: [lakeraven-ehr#225](https://github.com/lakeraven/lakeraven-ehr/issues/225) (`Not built yet`); confirmed not offered to patients.
- [ ] Downtime drill run on paper downtime forms, including the evening print-or-copy routine for the day sheet and each booked patient's allergy, medication and problem lists, and the rollback write block (security keys removed, open sessions ended, issued tokens revoked, test login per role group) on a training account; read-only snapshot not built yet: [lakeraven-ehr#915](https://github.com/lakeraven/lakeraven-ehr/issues/915) (`Not built yet`).
- [ ] Rollback criteria drafted on paper downtime procedures, with write access to the prior system recorded as secured or not (switching clinics only); rollback inside the product is not built yet: [lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134) (`Not built yet`).
- [ ] Public-health reporting route confirmed in writing: the current reportable-condition route for a switching clinic, a defined one for a new clinic; not confirmed is a no-go.
- [ ] Appointment volume for go-live week reduced by 25 to 40 percent and patients told.
- [ ] Baseline captured for the three full months ending at G-7 days (switching clinics only) or baseline plan recorded (new clinic).
- [ ] Prior system confirmed available read-only for the overlap (switching clinics only).

#### 24 hours before

- [ ] Final load finished and signed off before the go/no-go meeting (switching clinics only).
- [ ] Every user logs in again after the final configuration changes.
- [ ] Devices and network re-checked.
- [ ] Each interface re-checked: a live test on a real connection, or its fallback drilled and in place. None counted as verified against a mock.
- [ ] Printed day sheet and paper downtime forms in place at each station, including paper prescriptions and lab requisitions.
- [ ] Go/no-go meeting held; decision and signers recorded (project owner and clinical lead).
- [ ] Each of the three open owner decisions (Part 2 handling, state mandate scope, immunization registry route) recorded in writing by the owner (with counsel where named) before the go/no-go meeting. An unanswered one is a no-go. A clinic's own reading of the state mandate does not replace the owner's decision.
- [ ] The Lakeraven team's written confirmation of the rollback write block (security keys removed, open sessions ended, issued tokens revoked, each write path on the write-block list blocked, test login per role group) and who does it is on file. There are no read-only lookups after a rollback.
- [ ] Rollback criteria agreed and signed, including the default to rollback, the patient-safety trigger (either signer or a named deputy may call it alone), both deputies named, the G to G+90 days window and the 4 hour move to paper.
- [ ] Support contacts and the issue log shared with every staff member.

#### Morning of go-live

- [ ] IT contact confirms every workstation is up and every user logs in.
- [ ] First patient of the day, a real patient on the real schedule, registered and checked in as a test of the full path.
- [ ] Each interface confirmed as either live on a real connection or on its fallback, and staff know which.
- [ ] Prior system open read-only at the front desk for lookups (switching clinics only).
- [ ] Super-users in place and issue log open.
- [ ] Project owner and clinical lead check in at midday and at close of day.

## 7. First 90 days

**Applies to:** every clinic.
**Depends on:** 6. Go-live readiness.

The first 90 days turn a launch into a working clinic. Each stretch has one job.
### Days 1-30: stabilize

- Keep a daily issue log: what happened, who reported it, who owns it, and when it was fixed.
  Review it every day at a fixed time with the super-users.
- No customization. Do not change templates, order sets or workflows now. Log the request and
  wait for days 31-60. The only changes are fixes for safety or billing problems.
- Keep the prior system read-only until the overlap ends (switching clinics only).
- Keep the nightly paper copies going (phase 6) until G+90 days, unless paused or re-pointed after a rollback.

### Days 31-60: optimize

- **Permission audit.** The project owner, with the IT contact, reviews every user's access 30 to
  60 days after go-live. A product view for this is not built yet:
  [lakeraven-ehr#1344](https://github.com/lakeraven/lakeraven-ehr/issues/1344)
  (`Not built yet`). Until it is built, the IT contact lists each user and role by hand and
  the project owner signs the list. Remove anyone who should not have access.
- **Template tuning.** Work through the logged requests. Tune templates and order sets with
  the providers who use them. Change one thing at a time and ask the super-users to test.

### Days 61-90: measure and report

Measure the same four numbers again and compare them with the baseline from phase 1. A switching
clinic compares against its three full months ending at G-7 days. A new clinic compares against
its first four weeks after go-live week. Days in AR is not meaningful for a new clinic until
claims have had time to pay.

| Measure | Baseline | Day 61-90 | Change |
| --- | --- | --- | --- |
| Charge capture | Example: 91 percent | | |
| Days in AR | Example: 42 days | | |
| Charting time | Example: 14 minutes per visit | | |
| No-show rate | Example: 11 percent | | |

The figures above are synthetic. Use your own.

Write a 90-day report for the clinic board or director. Keep it to two pages:

1. What went live and when.
2. The four measures against the baseline, and what changed.
3. The issue log in numbers: how many, how long to fix, what recurred.
4. What the team will change next, and what is still unbuilt and how the clinic works around it.

### If the clinic leaves later

A clinic that later leaves Lakeraven needs a data export. Export on exit is not built yet:
[lakeraven-ehr#503](https://github.com/lakeraven/lakeraven-ehr/issues/503) and
[lakeraven-ehr#229](https://github.com/lakeraven/lakeraven-ehr/issues/229) (`Not built yet`).
Ask the Lakeraven team for the exit terms now, in writing, and file them with the contract.

### Checklist

#### Days 1-30

- [ ] Daily issue log started on G+1, with an owner for every entry.
- [ ] Daily review of the issue log held with the super-users.
- [ ] No customization rule announced; requests logged for days 31-60.
- [ ] Prior system read-only access ended on schedule and the final access list recorded (switching clinics only).

#### Days 31-60

- [ ] Permission audit done: every user's access reviewed by the project owner with the IT contact, 30 to 60 days after go-live, and unneeded access removed: [lakeraven-ehr#1344](https://github.com/lakeraven/lakeraven-ehr/issues/1344) (`Not built yet`).
- [ ] Template tuning done with the providers, one change at a time.
- [ ] Exit terms from Lakeraven requested in writing and filed.

#### Days 61-90

- [ ] Charge capture, days in AR, charting time and no-show rate measured and compared with the baseline (three full months ending at G-7 days for a switching clinic; the first four weeks after go-live week for a new clinic).
- [ ] Nightly paper copies kept every evening to G+90 days (unless paused or re-pointed after a rollback), then normal downtime procedures resume.
- [ ] 90-day report written and shared with the clinic board or director.
