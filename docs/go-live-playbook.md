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

Day 0 is the go-live date. Call it **G**. Every date below is counted back from G ("G-16 weeks")
or forward from it ("G+30 days"). Fix G first, then back-plan.

Phases 2 and 3 apply to switching clinics only. A new clinic skips them and loses nothing:
no other phase depends on them.

Several capabilities are not built yet: migration, the interfaces (e-prescribing, labs,
clearinghouse, patient portal), rollback and export on exit. Each is marked `Not built yet`, with
its open issue where one exists. Treat an unbuilt capability as absent. The playbook gives the
fallback the clinic uses instead, and the clinic trains and drills that fallback.

### Back-planned timeline

| When | What happens | Phase | Owner |
| --- | --- | --- | --- |
| G-16 weeks | Team named, go-live date fixed, baseline plan recorded; switching clinics have three months of baseline captured | 1. Plan | Project owner |
| G-16 weeks | Prior contract's notice period and renewal date found, before G is fixed (switching clinics only) | 1. Plan, 2. Exit the prior system | Project owner |
| G-14 weeks | Business associate agreement (BAA) executed | 4. Compliance | Project owner |
| G-14 weeks | Export formats, fees, timeline and write access confirmed in writing (switching clinics only) | 2. Exit the prior system | Billing lead |
| G-12 weeks | Migration scope written down (switching clinics only) | 3. Migrate | Clinical lead |
| G-12 weeks | Setup, configuration and interface work begin (new clinics: this is the whole build) | 1. Plan | IT contact |
| G-10 weeks | First test migration in a sandbox (switching clinics only) | 3. Migrate | IT contact |
| G-8 weeks | Super-users trained | 5. Train | Clinical lead |
| G-6 weeks | Test migration signed off (switching clinics only) | 3. Migrate | Project owner |
| G-6 weeks | Termination notice sent, only after the migration run exists and a test migration has passed (switching clinics only) | 2. Exit the prior system | Project owner |
| G-6 weeks to G-1 week | Role-by-role training; make-up sessions until G-1 week | 5. Train | Super-users |
| G-2 weeks | Downtime drill run; interface fallbacks drilled | 6. Go-live readiness | Office manager |
| G-1 week | Training complete | 5. Train | Office manager |
| G-3 to G-1 days | Data freeze in the prior system, then final load, reconciliation, sample audit and sign-off on the final load (switching clinics only) | 3. Migrate | Project owner |
| G-7 days | First readiness check | 6. Go-live readiness | Project owner |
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
  must still run past G, the overlap and a slip buffer, or be extended in writing. Check this
  before G is fixed.

### Back-plan the milestones

Count back from G. These are the minimum windows:

| Window | Minimum | Notes |
| --- | --- | --- |
| Migration and testing | 6 weeks, before G | Switching clinics: migration, reconciliation and interface work. New clinics: setup and interface work only. |
| Training | 4 to 6 weeks, before G | Super-users first, then each role group. |
| Overlap | 2 to 4 weeks, after G (G to G+2-4 weeks) | Switching clinics keep the prior system read-only for lookups. New clinics keep paper downtime forms ready. |

If a window before G does not fit, move G. Do not shorten the window. The overlap runs after G,
so it does not move G; it sets how long the prior contract must run.

### Capture the baseline

You cannot judge the first 90 days without a "before". The four measures:

- Charge capture: charges entered divided by visits completed.
- Days in AR: total accounts receivable divided by average daily charges.
- Charting time: average minutes per visit to finish the note.
- No-show rate: missed appointments divided by booked appointments.

**Switching clinic.** Capture the four measures for the three months before G, and keep the
numbers where the team can find them.

**New clinic.** No pre-go-live baseline exists. The first four weeks of operation become the
baseline, and the days 61-90 comparison in phase 7 is against those weeks. Record this plan
before go-live, and name who captures the numbers.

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
- [ ] 4 to 6 weeks reserved before G for training.
- [ ] 2 to 4 weeks reserved after G for the overlap.

#### Baseline

- [ ] Baseline captured for charge capture, days in AR, charting time and no-show rate, for the three months before G (switching clinics only).
- [ ] Baseline plan recorded: the first four weeks of operation are the baseline, with a named owner (new clinic).

## 2. Exit the prior system

**Applies to:** switching clinics only. Not applicable to a new clinic.
**Depends on:** 1. Plan.

Your contract with the current vendor sets the deadlines for this phase. Find them first. A
missed notice window can bind the clinic for another full term. Ending the contract too early is
just as bad: a no-go that moves G must never leave the clinic without a system.

### What to find and confirm

- **Termination notice.** How many days before the end of the term must you give notice, and in
  what form (certified letter, portal, email)? Write the last safe date on the project calendar.
- **Timing of the notice.** Do not send the termination notice until the migration run exists
  ([lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336), `Not built yet`)
  and a test migration has passed. Set the termination effective date so it falls after the
  overlap ends, plus a slip buffer in case G moves. If the contract cannot do that, get a written
  extension.
- **Auto-renewal date.** Many contracts renew on their own. Find the date and put a reminder 30
  days ahead of it.
- **Export.** Which formats will the vendor give you, what do they charge, and how long do they
  take? Get all three in writing. A verbal answer is not enough.
- **Independent backup.** Ask for a full copy of your data, delivered to the clinic, not only to
  Lakeraven. Archive it in storage the clinic controls and keep it for the retention period your
  state requires.
- **Read-only access, and write access.** The prior system is read-only during the overlap.
  Confirm the vendor keeps read-only access open through the overlap and confirm the date it
  ends. Rollback (phase 6) falls back to paper. The clinic can return to live use of the prior
  system only if the contract secures write access through the rollback window. Ask for that in
  writing; if it is not secured, say so in the rollback criteria.

### Suggested sequence

1. Project owner and billing lead read the contract and mark the dates (G-16 weeks).
2. Billing lead writes to the vendor asking for the export terms and write access (G-14 weeks).
3. Once the migration run exists and a test migration has passed, project owner sends the notice,
   with an effective date after the overlap plus the slip buffer (about G-6 weeks).
4. IT contact receives the backup, verifies it opens, and archives a second copy.
5. IT contact confirms read-only access on a real login, not only in an email.

### Checklist

- [ ] Termination notice window found in the contract and the last safe date put on the calendar (switching clinics only).
- [ ] Auto-renewal date found and a reminder set 30 days ahead (switching clinics only).
- [ ] Export formats, fees and timeline confirmed in writing by the prior system's vendor (switching clinics only).
- [ ] Migration run exists ([lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336), `Not built yet`) and a test migration has passed, before any termination notice is sent (switching clinics only).
- [ ] Termination notice sent with an effective date after the overlap plus a slip buffer, or a written extension obtained, and receipt confirmed (switching clinics only).
- [ ] Write access through the rollback window either secured in the contract or recorded as not available (switching clinics only).
- [ ] Independent backup of the full prior-system data received, verified to open, and archived in clinic-controlled storage (switching clinics only).
- [ ] Read-only access to the prior system confirmed through the overlap, with an end date, and tested with a real login (switching clinics only).
- [ ] A named person has access to the prior system for the whole overlap and knows how to look up an old chart (switching clinics only).

## 3. Migrate

**Applies to:** switching clinics only. Not applicable to a new clinic.
**Depends on:** 1. Plan, 2. Exit the prior system, 4. Compliance.

This phase moves patient records from the prior system into Lakeraven EHR. The BAA (phase 4)
comes first: no real chart goes anywhere, not even into a sandbox, before it is executed.

> **Not ready for cutover.** The data migration run (extract, load, reconcile, and roll back
> source records into RPMS) is not built yet:
> [lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336) (`Not built yet`).
> Until it ships, a migration is not ready for cutover. Fail closed: no switching clinic goes
> live on migrated data until the run exists and the test migration below has passed on it.
> The design is decided in
> [ADR 0021](adr/0021-a-source-neutral-migration-run-lives-in-the-engine.md). That ADR is a
> document, not a capability.

### Write the scope down

Write these decisions on one page and have the clinical lead and billing lead initial it:

- **Active patients.** Who counts as active? Example: seen in the last 36 months.
- **Inactive cutoff.** What happens to patients past the cutoff? Example: stay in the archive
  from phase 2, and are pulled in on request.
- **Documents.** Which documents move: scanned images, outside reports, letters, consent forms?
  Which stay in the archive?
- **Balance forward.** How are open patient balances carried over? State a single cutover date
  and have billing agree the balance total to the ledger.
- **Part 2 records.** Substance use disorder program records are not migrated (phase 4).

### Test migration

Run at least one test migration in a sandbox before the final load. A sandbox holds a copy and
touches no live record. Run a second if the first finds problems.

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

### Cutover: data freeze and final load

The final load moves the real data, so it gets its own checks.

1. **Data freeze.** At a stated time the prior system stops taking new entries. Staff work on
   paper from then until the final load is signed off. Keep the freeze as short as possible.
2. **Final load.** Run the final load between G-3 and G-1 days, so little changes between the
   load and go-live.
3. **Reconcile and audit.** Repeat the count reconciliation and a fresh 25-chart sample audit on
   the final load.
4. **Sign-off on the final load.** Sign off on the final load, not on the test migration.
   Entries made on paper during the freeze are keyed in and checked before go-live.

If the final load fails its reconciliation or audit, the clinic is not ready for cutover. The
prior system stays the system of record and the team sets a new G.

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
- [ ] Data freeze time announced and paper forms ready for the freeze (switching clinics only).
- [ ] Final load run between G-3 and G-1 days (switching clinics only).
- [ ] Final load reconciled and sample-audited; balance forward agreed to the prior system's ledger by the billing lead (switching clinics only).
- [ ] Final load signed off by the clinical lead, billing lead and project owner (switching clinics only).
- [ ] Entries made on paper during the freeze keyed in and checked (switching clinics only).

## 4. Compliance

**Applies to:** every clinic.
**Depends on:** 1. Plan.

Privacy and security steps that must be done before patient data goes anywhere.

### Rules

- **BAA first.** A business associate agreement between the clinic and Lakeraven is executed
  before any patient data moves, including test data copied from real charts. No exceptions.
  This is a signed-paper step, not a product feature. Keep the signed copy in the project folder
  and note the date. Recording the pilot clinic's own BAA in the product is
  [lakeraven-ehr#961](https://github.com/lakeraven/lakeraven-ehr/issues/961) (`Not built yet`);
  no clinic waits on it.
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
  consent and redisclosure rules. Labelling them
  ([lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906)), the Part 2
  boundary ([lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560)) and
  counsel's Part 2 answers ([lakeraven-ehr#534](https://github.com/lakeraven/lakeraven-ehr/issues/534))
  are all `Not built yet`. So Part 2 records are not migrated. They stay in the archived
  prior-system backup until those are built. A new clinic that runs a Part 2 program gets
  counsel's written sign-off before go-live.
- **Second factor.** Whether users need a second factor at go-live is an open decision:
  [lakeraven-ehr#1218](https://github.com/lakeraven/lakeraven-ehr/issues/1218). Single sign-on and
  multi-factor login are [lakeraven-ehr#531](https://github.com/lakeraven/lakeraven-ehr/issues/531)
  (`Not built yet`). Record the decision before the go/no-go meeting. DEA rules require
  two-factor authentication for electronic prescribing of controlled substances. That is not
  available, because e-prescribing is not built (phase 6).

### Checklist

- [ ] BAA between the clinic and Lakeraven executed before any patient data moves, signed copy and date filed in the project folder.
- [ ] List of Lakeraven's subcontractors that handle protected health information received, and a BAA confirmed for each.
- [ ] Named, minimal migration access list written, with each person's access and an end date (switching clinics only).
- [ ] Audit trail exported from the old system and stored with the backup (switching clinics only).
- [ ] Encryption in transit and at rest confirmed with the Lakeraven team, with the name and date of the person who confirmed it.
- [ ] Part 2 records excluded from migration and left in the archived prior-system backup, because labelling, the boundary and counsel's answers are not built: [lakeraven-ehr#906](https://github.com/lakeraven/lakeraven-ehr/issues/906), [lakeraven-ehr#560](https://github.com/lakeraven/lakeraven-ehr/issues/560), [lakeraven-ehr#534](https://github.com/lakeraven/lakeraven-ehr/issues/534) (`Not built yet`) (switching clinics only).
- [ ] If the clinic runs a Part 2 program, counsel's written sign-off obtained before go-live (new clinic and switching clinic alike).
- [ ] Second-factor decision recorded in writing: [lakeraven-ehr#1218](https://github.com/lakeraven/lakeraven-ehr/issues/1218). SSO and MFA are [lakeraven-ehr#531](https://github.com/lakeraven/lakeraven-ehr/issues/531) (`Not built yet`), so a decision that requires a second factor is not satisfied until one is in place.
- [ ] Controlled substances will not be e-prescribed; they go through the clinic's current prescribing route (phase 6).
- [ ] Every staff member has a personal login; no shared logins.

## 5. Train

**Applies to:** every clinic.
**Depends on:** 1. Plan.

Plan training role by role. Super-users are trained first, then each role group, with the
super-user in the room. Train the fallback, not the unbuilt feature: where an interface is not
built (phase 6), staff learn the fallback route they will use on day G.

### Training plan

| Role group | Format | Hours | Focus |
| --- | --- | --- | --- |
| Super-users (one per group) | Small-group workshop with the Lakeraven team, then practice | 12 | The whole system for their group, how to teach it, and how to log an issue. Trained first. |
| Providers | Instructor-led sessions, then practice in a training chart | 6 | Charting, orders, results. The clinic's current prescribing route and paper lab requisitions, not e-prescribing or lab orders in the system. |
| Front desk | Instructor-led, then scheduling practice | 5 | Registration, scheduling, check-in, insurance, payments, downtime forms. |
| Clinical staff | Instructor-led, then shadowing the super-user | 6 | Rooming, vitals, immunizations, medication lists, orders, filing paper lab results. |
| Billing | Instructor-led, then claim practice | 6 | Charge capture, balances, remittances, and the clinic's existing billing route for claims. |
| Office manager | Instructor-led | 4 | Reports, staff accounts, schedules, the issue log. |
| IT | Hands-on with the Lakeraven team | 6 | Accounts, devices, network, monitoring, the downtime process. |

### How to run it

- Train in the clinic's own workflows, using synthetic patients. Never train on a real chart.
- Hold a short skills check at the end. Anyone who cannot finish the core tasks gets more
  time before G.
- All training is complete by G-1 week. Make-up sessions run until then.
- Run the downtime drill and the interface fallback drills during training (see the readiness
  phase).
- Telehealth is not built yet:
  [lakeraven-ehr#176](https://github.com/lakeraven/lakeraven-ehr/issues/176)
  (`Not built yet`). Do not train on it or promise it to patients.

### Checklist

- [ ] Training plan written, one row per role group, with format and hours.
- [ ] Training calendar booked from G-6 weeks, all of it complete by G-1 week.
- [ ] Super-users trained first and passed a skills check.
- [ ] Synthetic training patients loaded; no real chart used for training.
- [ ] Providers trained, including the clinic's current prescribing route and paper lab requisitions, with hours logged per person.
- [ ] Front desk trained, including downtime forms.
- [ ] Clinical staff trained, including filing paper lab results.
- [ ] Billing trained on the clinic's existing billing route for claims.
- [ ] Office manager trained on reports and staff accounts.
- [ ] IT trained on accounts, devices and the downtime process.
- [ ] Anyone who missed a session has completed a make-up session by G-1 week.
- [ ] Training for migrated-data differences included for charts that look different from the old system (switching clinics only).

## 6. Go-live readiness

**Applies to:** every clinic.
**Depends on:** 1. Plan, 4. Compliance, 5. Train.

The readiness check runs three times: 7 days before, 24 hours before, and the morning of
go-live. After the second, the team holds the go/no-go meeting.

### Reduce the schedule

Cut appointment volume by 25 to 40 percent for go-live week. Tell patients early. Keep the open
slots for same-week urgent visits. Return to the normal schedule when the issue log is quiet,
not on a fixed date.

### Interfaces and fallbacks

None of the four interfaces below is built. For each, the clinic uses a fallback until it ships.
An interface is ready when either of these is true:

- it passes a live test on a real connection, not a mock; or
- its written fallback is in place and has been drilled.

Never tick an interface as verified against a mock adapter. A test that passes against a mock
proves nothing about the real connection.

- **E-prescribing.** `Not built yet`: the e-prescribing gateway is
  [lakeraven-ehr#708](https://github.com/lakeraven/lakeraven-ehr/issues/708) and pharmacy-network
  certification is [lakeraven-ehr#405](https://github.com/lakeraven/lakeraven-ehr/issues/405).
  Today there is only a mock adapter and a not-configured adapter. Fallback: the clinic's current
  prescribing route (phoned, faxed or paper prescriptions, as state rules allow). Controlled
  substances use that route too, since DEA two-factor rules cannot be met.
- **Labs.** `Not built yet`: reference-lab orders are
  [lakeraven-ehr#1273](https://github.com/lakeraven/lakeraven-ehr/issues/1273), results are
  [lakeraven-ehr#1274](https://github.com/lakeraven/lakeraven-ehr/issues/1274), and site interface
  validation is [lakeraven-ehr#1275](https://github.com/lakeraven/lakeraven-ehr/issues/1275).
  Fallback: paper requisitions, with results filed by hand in the chart.
- **Clearinghouse (claim submission).** `Not built yet`. No issue tracks it. Fallback: the
  clinic's existing billing route.
- **Patient portal.** `Not built yet`: view, download and transmit is
  [lakeraven-ehr#225](https://github.com/lakeraven/lakeraven-ehr/issues/225). Fallback: the
  portal is not offered to patients. Do not announce it.

### Downtime drill

Run a downtime drill at least once before G, ideally at G-2 weeks. The read-only snapshot of
the day's patients for when RPMS is down is not built yet:
[lakeraven-ehr#915](https://github.com/lakeraven/lakeraven-ehr/issues/915)
(`Not built yet`). Until it is built, the drill runs on paper downtime forms: a printed day
sheet, blank encounter forms, a paper prescription log, and a way to enter paper records after
the outage. Print the day sheet each morning during go-live week. Drill the interface fallbacks
in the same session.

### Go/no-go criteria

The team goes live only if every item below is true. If one is false, the answer is no-go and
the team picks a new date. A no-go that moves G must not leave a switching clinic without a
system (phase 2).

- Every role group has at least one trained super-user.
- Every named user logs in on their own device and sees only what their role allows.
- Each interface either passes a live test on a real connection, not a mock, or has its written
  fallback in place and drilled. None is counted as verified against a mock adapter.
- The BAA is executed and every item on the compliance checklist is complete, including the
  subcontractor BAAs and, for a clinic with a Part 2 program, counsel's sign-off.
- The second factor decision is recorded. An unrecorded decision is a no-go. If the decision
  requires a second factor that is not in place, that is a no-go.
- The downtime drill was run and the clinic can work on paper.
- The rollback criteria below are agreed and written down.
- For switching clinics: the final load is signed off (not only the test migration), and the
  prior system is confirmed available read-only for the overlap. Until the migration run exists,
  this is a no-go.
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
write access through the rollback window (phase 2).

Agree these terms at the go/no-go meeting and write them down:

- **Triggers.** Roll back if any of these is true: a patient-safety event traced to the system;
  the schedule or charting cannot be used for the clinic's core visits; a required interface
  fallback fails; or the project owner and clinical lead agree the clinic cannot continue.
- **When.** A patient-safety trigger applies at any time during the overlap. The decision is made
  as soon as a trigger fires. There is no cutoff hour.
- **Rollback time.** The clinic is working on paper within 4 hours of the decision.
- **Who decides.** The project owner and the clinical lead, together.
- **Data entered since go-live.** Named staff print or list what was entered in Lakeraven EHR
  since G, for use on paper. Export on exit is not built yet
  ([lakeraven-ehr#503](https://github.com/lakeraven/lakeraven-ehr/issues/503),
  [lakeraven-ehr#229](https://github.com/lakeraven/lakeraven-ehr/issues/229), `Not built yet`),
  so nothing is carried back electronically.

### Checklist

#### 7 days before

- [ ] Every user in every role group logs in successfully on their own device.
- [ ] Devices work: workstations, printers, scanners, card readers and tablets tested in each room.
- [ ] Network and internet failover tested.
- [ ] E-prescribing: live test passed on a real connection, or the written fallback (the clinic's current prescribing route) in place; not verified against a mock: [lakeraven-ehr#708](https://github.com/lakeraven/lakeraven-ehr/issues/708), [lakeraven-ehr#405](https://github.com/lakeraven/lakeraven-ehr/issues/405) (`Not built yet`).
- [ ] Labs: live test passed on a real connection, or paper requisitions and hand-filed results in place as the fallback: [lakeraven-ehr#1273](https://github.com/lakeraven/lakeraven-ehr/issues/1273), [lakeraven-ehr#1274](https://github.com/lakeraven/lakeraven-ehr/issues/1274), [lakeraven-ehr#1275](https://github.com/lakeraven/lakeraven-ehr/issues/1275) (`Not built yet`).
- [ ] Clearinghouse (`Not built yet`, no issue): the clinic's existing billing route confirmed as the fallback.
- [ ] Patient portal: [lakeraven-ehr#225](https://github.com/lakeraven/lakeraven-ehr/issues/225) (`Not built yet`); confirmed not offered to patients.
- [ ] Downtime drill run on paper downtime forms; read-only snapshot not built yet: [lakeraven-ehr#915](https://github.com/lakeraven/lakeraven-ehr/issues/915) (`Not built yet`).
- [ ] Rollback criteria drafted on paper downtime procedures; rollback inside the product is not built yet: [lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134) (`Not built yet`).
- [ ] Appointment volume for go-live week reduced by 25 to 40 percent and patients told.
- [ ] Baseline captured (switching clinics only) or baseline plan recorded (new clinic).
- [ ] Prior system confirmed available read-only for the overlap (switching clinics only).
- [ ] Final load signed off (switching clinics only).

#### 24 hours before

- [ ] Every user logs in again after the final configuration changes.
- [ ] Each interface re-checked: a live test on a real connection, or its fallback drilled and in place. None counted as verified against a mock.
- [ ] Printed day sheet and paper downtime forms in place at each station, including paper prescriptions and lab requisitions.
- [ ] Go/no-go meeting held; decision and signers recorded (project owner and clinical lead).
- [ ] Rollback criteria agreed and signed, including the patient-safety trigger and the 4 hour move to paper.
- [ ] Support contacts and the issue log shared with every staff member.

#### Morning of go-live

- [ ] IT contact confirms every workstation is up and every user logs in.
- [ ] First patient of the day registered and checked in as a test of the full path.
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
- Keep volume reduced until the issue log is quiet, then step back to normal.
- Keep the prior system read-only until the overlap ends (switching clinics only).

### Days 31-60: optimize

- **Permission audit.** The clinic administrator reviews every user's access 30 to 60 days after
  go-live. A product view for this is not built yet:
  [lakeraven-ehr#1344](https://github.com/lakeraven/lakeraven-ehr/issues/1344)
  (`Not built yet`). Until it is built, the IT contact lists each user and role by hand and
  the project owner signs the list. Remove anyone who should not have access.
- **Template tuning.** Work through the logged requests. Tune templates and order sets with
  the providers who use them. Change one thing at a time and ask the super-users to test.

### Days 61-90: measure and report

Measure the same four numbers again and compare them with the baseline from phase 1. A switching
clinic compares against its three months before G. A new clinic compares against its first four
weeks of operation.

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
Ask the Lakeraven team for the current exit terms now, in writing, and file them with the
contract, the same way phase 2 treats the prior vendor.

### Checklist

#### Days 1-30

- [ ] Daily issue log started on G+1, with an owner for every entry.
- [ ] Daily review of the issue log held with the super-users.
- [ ] No customization rule announced; requests logged for days 31-60.
- [ ] Prior system read-only access ended on schedule and the final access list recorded (switching clinics only).

#### Days 31-60

- [ ] Permission audit done: every user's access reviewed by the clinic administrator, 30 to 60 days after go-live, and unneeded access removed: [lakeraven-ehr#1344](https://github.com/lakeraven/lakeraven-ehr/issues/1344) (`Not built yet`).
- [ ] Template tuning done with the providers, one change at a time.
- [ ] Exit terms from Lakeraven requested in writing and filed.

#### Days 61-90

- [ ] Charge capture, days in AR, charting time and no-show rate measured and compared with the baseline (three months before G for a switching clinic; the first four weeks for a new clinic).
- [ ] 90-day report written and shared with the clinic board or director.
