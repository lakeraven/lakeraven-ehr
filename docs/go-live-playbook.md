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

Some capabilities this playbook mentions are not built yet. Each one is linked to its open issue
and marked `Not built yet`. Where a capability is not built, the playbook says what the clinic
does instead. Treat an unbuilt capability as absent. Do not plan the go-live around it.

### Back-planned timeline

| When | What happens | Phase | Owner |
| --- | --- | --- | --- |
| G-16 weeks | Team named, go-live date fixed, baseline measures started | 1. Plan | Project owner |
| G-16 weeks | Termination notice window and renewal date found (switching clinics only) | 2. Exit the prior system | Project owner |
| G-14 weeks | Business associate agreement (BAA) executed | 4. Compliance | Project owner |
| G-14 weeks | Export formats, fees and timeline confirmed in writing (switching clinics only) | 2. Exit the prior system | Billing lead |
| G-12 weeks | Migration scope written down (switching clinics only) | 3. Migrate | Clinical lead |
| G-12 weeks | Setup, configuration and interface testing begin (new clinics: this is the whole build) | 1. Plan | IT contact |
| G-10 weeks | First test migration in a sandbox (switching clinics only) | 3. Migrate | IT contact |
| G-8 weeks | Super-users trained | 5. Train | Clinical lead |
| G-6 weeks | Migration and testing complete; sign-off (switching clinics only) | 3. Migrate | Project owner |
| G-6 to G-2 weeks | Role-by-role training | 5. Train | Super-users |
| G-2 weeks | Training complete; downtime drill run | 5. Train, 6. Go-live readiness | Office manager |
| G-7 days | First readiness check | 6. Go-live readiness | Project owner |
| G-24 hours | Second readiness check; go/no-go meeting | 6. Go-live readiness | Project owner |
| G | Morning check; go-live | 6. Go-live readiness | Project owner |
| G to G+14 days | Overlap: prior system stays read-only (switching clinics only) | 2. Exit the prior system | IT contact |
| G+1 to G+30 days | Stabilize | 7. First 90 days | Clinical lead |
| G+31 to G+60 days | Optimize | 7. First 90 days | Clinical lead |
| G+61 to G+90 days | Measure and report | 7. First 90 days | Project owner |

### Example clinic used in this playbook

Example Valley Clinic is a synthetic clinic with about 12 staff. Dr. Avery Test is the clinical
lead. Jordan Sample is the project owner. Casey Demo is the billing lead. Riley Placeholder is the
IT contact. Use them as a pattern for who does what, nothing more.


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
| Billing lead | Owns charge capture, claims and the clearinghouse. |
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
- A Monday or Tuesday, so the whole team is in for the first week and Lakeraven support is
  staffed.

### Back-plan the milestones

Count back from G. These are the minimum windows:

| Window | Minimum | Notes |
| --- | --- | --- |
| Migration and testing | 6 weeks | Switching clinics: migration, reconciliation and interface testing. New clinics: setup and interface testing only. |
| Training | 4 to 6 weeks | Super-users first, then each role group. |
| Overlap | 2 to 4 weeks | Switching clinics keep the prior system available read-only. New clinics keep paper downtime forms ready. |

If a window does not fit before G, move G. Do not shorten the window.

### Capture the baseline before go-live

You cannot judge the first 90 days without a "before". Capture these four measures for the last
three full months before go-live, and keep the numbers where the team can find them:

- Charge capture: charges entered divided by visits completed.
- Days in AR: average days from claim to payment.
- Charting time: average minutes per visit to finish the note.
- No-show rate: missed appointments divided by booked appointments.

A new clinic has no history. Use the first four weeks of operation as a starting point, or
borrow a published figure for a similar clinic and label it as borrowed.

### Checklist

#### Team

- [ ] Project owner named and has agreed in writing (Example: Jordan Sample).
- [ ] Clinical lead named and has agreed in writing.
- [ ] Billing lead named.
- [ ] IT contact named; the Lakeraven team has their contact route.
- [ ] One super-user named per role group (providers, front desk, clinical staff, billing, office manager, IT).
- [ ] Weekly project meeting on every calendar from G-16 weeks to G.

#### Date and windows

- [ ] Go-live date G chosen, away from busy season and year-end billing close.
- [ ] Milestones back-planned from G using the table above.
- [ ] At least 6 weeks reserved for migration and testing (switching clinics only); new clinics reserve 6 weeks for setup and interface testing.
- [ ] 4 to 6 weeks reserved for training.
- [ ] 2 to 4 weeks reserved for overlap.

#### Baseline

- [ ] Baseline for charge capture, days in AR, charting time and no-show rate captured for the last three full months before go-live.
- [ ] Baseline numbers stored where the project owner and billing lead can both read them.


## 2. Exit the prior system

**Applies to:** switching clinics only. Not applicable to a new clinic.
**Depends on:** 1. Plan.

Your contract with the current vendor sets the deadlines for this phase. Find them first. A
missed notice window can bind the clinic for another full term.

### What to find and confirm

- **Termination notice.** How many days before the end of the term must you give notice, and in
  what form (certified letter, portal, email)? Write the last safe date on the project calendar.
- **Auto-renewal date.** Many contracts renew on their own. Find the date and put a reminder 30
  days ahead of it.
- **Export.** Which formats will the vendor give you, what do they charge, and how long do they
  take? Get all three in writing. A verbal answer is not enough.
- **Independent backup.** Ask for a full copy of your data, delivered to the clinic, not only to
  Lakeraven. Archive it in storage the clinic controls and keep it for the retention period your
  state requires.
- **Read-only access.** Confirm the vendor will keep read-only access open through the overlap,
  and confirm the date it ends. Providers need old records during the first weeks.

### Suggested sequence

1. Project owner and billing lead read the contract and mark the dates (G-16 weeks).
2. Billing lead writes to the vendor asking for the export terms (G-14 weeks).
3. Project owner decides the notice date from G and the renewal date, and sends the notice.
4. IT contact receives the backup, verifies it opens, and archives a second copy.
5. IT contact confirms read-only access on a real login, not only in an email.

### Checklist

- [ ] Termination notice window found in the contract and the last safe date put on the calendar (switching clinics only).
- [ ] Auto-renewal date found and a reminder set 30 days ahead (switching clinics only).
- [ ] Termination notice sent and receipt confirmed (switching clinics only).
- [ ] Export formats, fees and timeline confirmed in writing by the prior system's vendor (switching clinics only).
- [ ] Independent backup of the full prior-system data received, verified to open, and archived in clinic-controlled storage (switching clinics only).
- [ ] Read-only access to the prior system confirmed through the overlap, with an end date, and tested with a real login (switching clinics only).
- [ ] A named person has access to the prior system for the whole overlap and knows how to look up an old chart (switching clinics only).


## 3. Migrate

**Applies to:** switching clinics only. Not applicable to a new clinic.
**Depends on:** 1. Plan, 2. Exit the prior system.

This phase moves patient records from the prior system into Lakeraven EHR.

> **Not ready for cutover.** The data migration run (extract, load, reconcile, and roll back
> source records into RPMS) is not built yet:
> [lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336) (`Not built yet`).
> Until it ships, a migration is not ready for cutover. Fail closed: no switching clinic goes
> live on migrated data until the run exists and the test migration below has passed on it.
> The design is decided in
> [ADR 0021](adr/0021-a-source-neutral-migration-run-lives-in-the-engine.md). That ADR is a
> document, not a capability.

Everything below is the procedure the clinic follows once the run exists. The clinic can do the
scoping and the sign-off criteria now.

### Write the scope down

Write these decisions on one page and have the clinical lead and billing lead initial it:

- **Active patients.** Who counts as active? Example: seen in the last 36 months.
- **Inactive cutoff.** What happens to patients past the cutoff? Example: stay in the archive
  from phase 2, and are pulled in on request.
- **Documents.** Which documents move: scanned images, outside reports, letters, consent forms?
  Which stay in the archive?
- **Balance forward.** How are open patient balances carried over? State a single cutover date
  and have billing agree the balance total to the ledger.

### Test migration

Run at least one test migration in a sandbox before the real one. A sandbox holds a copy and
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

The counts above are synthetic.

### Sign-off

The clinical lead signs off clinical data. The billing lead signs off balances. The project owner
signs off the migration as a whole. Nobody signs on a count that has an unexplained difference.

### Checklist

- [ ] Migration scope written down: active patients, inactive cutoff, documents, balance forward, initialed by the clinical lead and billing lead (switching clinics only).
- [ ] Data migration run is built and available to the clinic: [lakeraven-ehr#1336](https://github.com/lakeraven/lakeraven-ehr/issues/1336) (`Not built yet`). Until then the migration is not ready for cutover.
- [ ] At least one test migration run in a sandbox (switching clinics only).
- [ ] Counts reconciled per data type, every difference explained in writing (switching clinics only).
- [ ] Sample audit of at least 25 charts done by a clinician with differences logged and fixed (switching clinics only).
- [ ] Balance forward agreed to the prior system's ledger by the billing lead (switching clinics only).
- [ ] Sign-off recorded by the clinical lead, billing lead and project owner (switching clinics only).
- [ ] Final migration scheduled and a way back agreed if it fails, in line with [ADR 0021](adr/0021-a-source-neutral-migration-run-lives-in-the-engine.md) (switching clinics only).


## 4. Compliance

**Applies to:** every clinic.
**Depends on:** 1. Plan.

Privacy and security steps that must be done before patient data goes anywhere.

### Rules

- **BAA first.** A business associate agreement between the clinic and Lakeraven is executed
  before any patient data moves, including test data copied from real charts. No exceptions.
  The pilot clinic's BAA should be executed and recorded before go-live:
  [lakeraven-ehr#961](https://github.com/lakeraven/lakeraven-ehr/issues/961) (`Not built yet`).
  Until recording it in the product is built, keep the signed copy in the project folder and
  note the date there.
- **Named, minimal access list.** For a migration, write down each person who may touch the data
  and only the access they need. Remove them when the migration is done. (Switching clinics
  only.)
- **Audit trail from the old system.** Export the audit trail from the prior system so that
  access history before go-live is preserved. (Switching clinics only.)
- **Encryption.** Confirm encryption in transit and at rest with the Lakeraven team, and note
  who confirmed it and when. This covers the app, the interfaces, and any backup you hold.
- **Second factor.** Whether pilot users need a second factor at go-live is an open decision:
  [lakeraven-ehr#1218](https://github.com/lakeraven/lakeraven-ehr/issues/1218)
  (open decision, `Not built yet`). Make the decision before the go/no-go meeting and record it.

Substance-use-disorder records and other specially protected data follow the clinic's own
policy. Ask the clinic's compliance contact if you are unsure.

### Checklist

- [ ] BAA between the clinic and Lakeraven executed before any patient data moves, signed copy filed in the project folder.
- [ ] BAA execution recorded: [lakeraven-ehr#961](https://github.com/lakeraven/lakeraven-ehr/issues/961) (`Not built yet`).
- [ ] Named, minimal migration access list written, with each person's access and an end date (switching clinics only).
- [ ] Audit trail exported from the old system and stored with the backup (switching clinics only).
- [ ] Encryption in transit and at rest confirmed with the Lakeraven team, with the name and date of the person who confirmed it.
- [ ] Decision recorded on whether pilot users need a second factor at go-live: [lakeraven-ehr#1218](https://github.com/lakeraven/lakeraven-ehr/issues/1218) (open decision, `Not built yet`).
- [ ] Every staff member has a personal login; no shared logins.
- [ ] Staff have read and signed the clinic's privacy and security policies.


## 5. Train

**Applies to:** every clinic.
**Depends on:** 1. Plan.

Plan training role by role. Super-users are trained first, then each role group, with the
super-user in the room.

### Training plan

| Role group | Format | Hours | Focus |
| --- | --- | --- | --- |
| Super-users (one per group) | Small-group workshop with the Lakeraven team, then practice | 12 | The whole system for their group, how to teach it, and how to log an issue. Trained first. |
| Providers | Instructor-led sessions, then practice in a training chart | 6 | Charting, orders, e-prescribing, results, patient portal messages. |
| Front desk | Instructor-led, then scheduling practice | 5 | Registration, scheduling, check-in, insurance, payments, downtime forms. |
| Clinical staff | Instructor-led, then shadowing the super-user | 6 | Rooming, vitals, immunizations, medication lists, orders, results. |
| Billing | Instructor-led, then claim practice | 6 | Charge capture, claims, clearinghouse, remittances, balances. |
| Office manager | Instructor-led | 4 | Reports, staff accounts, schedules, the issue log. |
| IT | Hands-on with the Lakeraven team | 6 | Accounts, devices, interfaces, monitoring, the downtime process. |

The hours above are a starting point. Adjust them to your clinic, but do not drop a row.

### How to run it

- Train in the clinic's own workflows, using synthetic patients. Never train on a real chart.
- Give each person a task list to finish, not a slide deck to watch.
- Hold a short skills check at the end. Anyone who cannot finish the core tasks gets more
  time before G.
- Schedule training away from clinic hours where possible. Where it cannot be, cut the
  appointment load so the person is free.
- Run the downtime drill during training (see the readiness phase).
- If telehealth will start at go-live, it is not built yet:
  [lakeraven-ehr#176](https://github.com/lakeraven/lakeraven-ehr/issues/176)
  (`Not built yet`). Do not train on it or promise it to patients.

### Checklist

- [ ] Training plan written, one row per role group, with format and hours.
- [ ] Training calendar booked for 4 to 6 weeks before G.
- [ ] Super-users trained first and passed a skills check.
- [ ] Synthetic training patients loaded; no real chart used for training.
- [ ] Providers trained, with hours logged per person.
- [ ] Front desk trained, including downtime forms.
- [ ] Clinical staff trained.
- [ ] Billing trained, including claim submission to the clearinghouse.
- [ ] Office manager trained on reports and staff accounts.
- [ ] IT trained on accounts, devices and interfaces.
- [ ] Anyone who missed a session has a make-up session booked before G-1 week.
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

### Downtime drill

Run a downtime drill at least once before G, ideally at G-2 weeks. The read-only snapshot of
the day's patients for when RPMS is down is not built yet:
[lakeraven-ehr#915](https://github.com/lakeraven/lakeraven-ehr/issues/915)
(`Not built yet`). Until it is built, the drill runs on paper downtime forms: a printed day
sheet, blank encounter forms, a paper prescription log, and a way to enter paper records after
the outage. Print the day sheet each morning during go-live week.

### Go/no-go criteria

The team goes live only if every item below is true. If one is false, the answer is no-go and
the team picks a new date.

- Every role group has at least one trained super-user.
- Every named user logs in on their own device and sees only what their role allows.
- All interfaces pass a live test: labs, e-prescribing, clearinghouse and patient portal.
- The BAA is executed and the compliance checklist is complete.
- The downtime drill was run and the clinic can work on paper.
- The rollback criteria below are agreed and written down.
- The decision on a second factor is recorded.
- For switching clinics: migration is signed off and the prior system is confirmed available
  read-only for the overlap. Until the migration run exists, this is a no-go.
- The baseline measures from phase 1 are captured.

**Signed off by:** the project owner and the clinical lead, in the go/no-go meeting. The billing
lead and IT contact attend and each state any open concern before the sign-off.

### Rollback criteria

Rollback means moving the clinic back to the fallback. Rollback in the product, reverting to the
previous state within minutes, is not built yet:
[lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134)
(`Not built yet`). Until it is built:

- A switching clinic returns to the prior system, which the overlap keeps available.
- A new clinic returns to paper downtime procedures.

Agree these terms at the go/no-go meeting and write them down:

- **Triggers.** Roll back if any of these is true: a patient-safety event traced to the system;
  the schedule or charting cannot be used for the clinic's core visits; a required interface is
  down with no workaround; or the project owner and clinical lead agree the clinic cannot
  continue.
- **Decision time.** The decision is made by 12:00 on day 1 of go-live. If the clinic has not rolled back by then,
  the team does not roll back after that hour without a new go/no-go meeting.
- **Rollback time.** The clinic is working on the fallback within 4 hours of the decision. That
  is the time to move the clinic back to the prior system or to paper, not a time to revert data
  inside Lakeraven EHR.
- **Who decides.** The project owner and the clinical lead, together.
- **Data entered since go-live.** The team agrees how entries made in Lakeraven EHR are carried
  back to the fallback, and who does it.

### Checklist

#### 7 days before

- [ ] Every user in every role group logs in successfully on their own device.
- [ ] Devices work: workstations, printers, scanners, card readers and tablets tested in each room.
- [ ] Network and internet failover tested, with the IT contact's result recorded.
- [ ] Interfaces verified in test: labs, e-prescribing, clearinghouse and patient portal.
- [ ] Downtime drill run on paper downtime forms; read-only snapshot not built yet: [lakeraven-ehr#915](https://github.com/lakeraven/lakeraven-ehr/issues/915) (`Not built yet`).
- [ ] Rollback criteria drafted; in-product rollback not built yet: [lakeraven-ehr#134](https://github.com/lakeraven/lakeraven-ehr/issues/134) (`Not built yet`).
- [ ] Appointment volume for go-live week reduced by 25 to 40 percent and patients told.
- [ ] Baseline measures (charge capture, days in AR, charting time, no-show rate) confirmed captured.
- [ ] Prior system confirmed available read-only for the overlap (switching clinics only).
- [ ] Final migration sign-off recorded (switching clinics only).

#### 24 hours before

- [ ] Every user logs in again after the final configuration changes.
- [ ] Interfaces re-verified with one live test message each: labs, e-prescribing, clearinghouse and patient portal.
- [ ] Printed day sheet and paper downtime forms in place at each station.
- [ ] Go/no-go meeting held; decision and signers recorded (project owner and clinical lead).
- [ ] Rollback criteria agreed and signed, including the 12:00 decision time and the 4 hour move to the fallback.
- [ ] Support contacts and the issue log shared with every staff member.
- [ ] Super-users know where they are stationed on go-live day.

#### Morning of go-live

- [ ] IT contact confirms every workstation is up and every user can log in.
- [ ] First patient of the day registered and checked in as a test of the full path.
- [ ] Interfaces confirmed live: labs, e-prescribing, clearinghouse and patient portal.
- [ ] Day sheet printed.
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
- Run a short daily huddle for the first two weeks.
- Keep the prior system read-only until the overlap ends (switching clinics only).

### Days 31-60: optimize

- **Permission audit.** The clinic administrator reviews every user's access 30 to 60 days after
  go-live. A product view for this is not built yet:
  [lakeraven-ehr#1344](https://github.com/lakeraven/lakeraven-ehr/issues/1344)
  (`Not built yet`). Until it is built, the IT contact lists each user and role by hand and
  the project owner signs the list. Remove anyone who should not have access.
- **Template tuning.** Work through the logged requests. Tune templates and order sets with
  the providers who use them. Change one thing at a time and ask the super-users to test.
- Review the issue log for patterns, and turn each pattern into a training fix or a workflow fix.

### Days 61-90: measure and report

Measure each baseline from phase 1 against the same four numbers now:

| Measure | Baseline (before go-live) | Day 61-90 | Change |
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
4. What the team will change in the next 90 days.
5. What is still unbuilt in the product and how the clinic is working around it.

### If the clinic leaves later

A clinic that later leaves Lakeraven needs a data export. Export on exit is not built yet:
[lakeraven-ehr#503](https://github.com/lakeraven/lakeraven-ehr/issues/503) and
[lakeraven-ehr#229](https://github.com/lakeraven/lakeraven-ehr/issues/229) (`Not built yet`).
Ask the Lakeraven team for the current exit terms now, in writing, and file them with the
contract, the same way phase 2 treats the prior vendor.

### Checklist

#### Days 1-30

- [ ] Daily issue log started on day 1, with an owner for every entry.
- [ ] Daily review of the issue log held with the super-users.
- [ ] No customization rule announced; requests logged for days 31-60.
- [ ] Appointment volume returned to normal only after the issue log went quiet.
- [ ] Prior system read-only access ended on schedule and the final access list recorded (switching clinics only).

#### Days 31-60

- [ ] Permission audit done: every user's access reviewed by the clinic administrator, 30 to 60 days after go-live, and unneeded access removed: [lakeraven-ehr#1344](https://github.com/lakeraven/lakeraven-ehr/issues/1344) (`Not built yet`).
- [ ] Template tuning done with the providers, one change at a time.
- [ ] Training refreshers held for the topics that recur in the issue log.
- [ ] Exit terms from Lakeraven requested in writing and filed.

#### Days 61-90

- [ ] Charge capture, days in AR, charting time and no-show rate measured and compared with the pre-go-live baseline.
- [ ] 90-day report written and shared with the clinic board or director.
- [ ] Open issues from the log handed to the Lakeraven team as a prioritized list.
- [ ] Plan for the next 90 days agreed by the project owner and clinical lead.
