# RPMS e-prescribing HL7 fixtures

Outbound messages RPMS's pharmacy package built for e-prescribing, for the gateway's HL7
listener (#708). RPMS wrote every message; none was typed or edited. There is no real patient,
prescriber or pharmacy data: the values are synthetic test values or the demo build's synthetic
seed data. The one real-world code is a public drug product NDC (see "Trigger steps").

| File | Routine / entry point | What it is |
|---|---|---|
| `newrx-omp-o09.hl7` | `NEWRX^APSPES1(9001)` | New prescription, adult. MSH PID ORC RXO RXR ZSL DG1 AL1 |
| `newrx-omp-o09-compound-controlled-pediatric.hl7` | `NEWRX^APSPES1(9002)` | New prescription for a child, schedule IV compound. MSH PID ORC RXO RXR ZCS ZSL RXC DG1 AL1 OBX OBX |
| `cancel-omp-o09.hl7` | `CANCEL^APSPES6(9001)` | Cancel of the first prescription (ORC-1 `DC`). MSH PID ORC RXO RXR |

Between them the two NewRx messages carry every segment `NEWRX^APSPES1` can add. ZCS needs a
controlled drug, RXC a compound, and OBX a patient under 18 with a weight or height on file.

**Format.** Each segment ends in CR (`\r`), with no LF and no MLLP framing (HLO sends VT before
the message and FS CR after it). The bytes are the header and segments HLO stored (`^HLB`,
`^HLA`), read back with `$$GETMSG^HLOMSG` and `$$HLNEXT^HLOMSG`. Nothing is normalised. These
are not captures from a socket.

## Build

`ghcr.io/lakeraven/openrpms@sha256:b5608b5a40caff337eaabc1ce8d1bc8b8a9c0354488aa9557493e2ed3c2edf77`
(the digest CI pins, `bcer-9.0-20261124-60d39b6-ydb-demo`).

## Link and application settings

**The build has no `APSP EPRES` entry in HL LOGICAL LINK (#870).** `generate/zzset.m` creates
one, so these are the settings used here, not a site's:

| Setting | Value |
|---|---|
| Name | `APSP EPRES` |
| Institution | 7819 (DEMO IHS CLINIC) |
| LLP type | TCP |
| TCP/IP address | `127.0.0.1` |
| TCP/IP port and optimized port | `19999` (nothing listens) |
| Service type | client (`C`) |

The build does ship the HLO application `APSP RPMS` (#779.2, package file `^HLD(779.2)`):

| Inbound message | Queue | Handler |
|---|---|---|
| `RDE^O25` (refill request) | `APSP RDE` | `REFRES^APSPES2` |
| `ORP^O10` (application response) | `APSP ORP` | `ARSP^APSPES1` |
| `RDS^O13` (dispense) | `APSP RDS` | `DISP^APSPES2` |
| `RRE^O12` | `APSP RRE` | `ARSPRE^APSPES1` |
| `RDE^O11` (change request) | | `CHANGE^APSPESC` |
| `MFK^M02` | | `MFK^APSPES9` |

Outbound `NEWRX` and `CANCEL` send to receiving application `SURESCRIPTS` on queue `APSP ERX`,
with accept and application ACK type `AL`, accept-ACK callback `CACK^APSPES1` and failure
callback `FAILURE^APSPES4`.

## Trigger steps

Use a throwaway container: the scripts write globals directly.

1. In rpms-rpc:
   `RPMS_IMAGE=<digest above> LAKERAVEN_EHR_PATH=<this repo> bin/cloud_rpms up`
2. Cut the container off the network, then check only `lo` is left:
   `docker network disconnect rpms-rpc_default rpms-rpc-rpms-1`
   `docker exec rpms-rpc-rpms-1 ls /sys/class/net`
3. Copy `generate/zzset.m` and `generate/zzgen.m` to `/tmp/zz/` in the container.
4. Run each once with `yottadb -run zzset`, then `yottadb -run zzgen`, with
   `ydb_routines="/tmp/zz(/tmp/zz) /data/mo(/data/r) /opt/yottadb/current/libyottadbutil.so"`,
   `ydb_gbldir=/data/g/rpms.gld`, `ydb_dist=/opt/yottadb/current`, `ydb_chset=M`,
   `ydb_lvnullsubs=2`, `ydb_zquit_anyway=1`, `ydb_ztrap_form=popadaptive`, and stdin from
   `/dev/null`. The messages land in `/tmp/zz/*.hl7`.

`zzset` sets up: synthetic clinic and facility phone numbers; an SPI for the demo prescriber `PROFILE,MD` (who already has the example NPI
`1234567893` and DEA `AP1234563`); synthetic address and phone on two demo patients, and for the
child only a new birth date and SSN (the adult keeps the demo build's SSN `666010101`); a test pharmacy in APSP PHARMACY LIST (#9009033.9, NCPDP ID
`9999999`); a compound, schedule IV version of one demo drug; the child's weight and height; and
prescriptions 9001 and 9002, copied from the demo's seeded prescription. Allergies come from the
demo build.

Values left as the demo build has them include the facility (`DEMO IHS CLINIC`, `123 ELM STREET`,
`ANYWHERE`, `IL`, `99999`), the patient and prescriber names, and the drug data: the compound's ingredient in
RXC-2 carries the public product NDC the demo's lisinopril entry holds.

No HLO process is started, so the messages stay queued and are never transmitted.

Problems met while generating:

- `HLOSITE` increments its queue counter with `@VARIABLE+AMOUNT` on non-Caché M, so the first
  message ever queued for a link fails with `%YDB-E-GVUNDEF`. `zzset` sets the counter to 0.
- The session needs `DUZ("AG")`, or `VADPT6` fails while building PID.
- Running `CANCEL^APSPES6` prints a compile warning (`%YDB-W-DONOBLOCK`, line 192 of
  `APSPES6`). The message is still built.

## Renewal response: no fixture

A renewal response (`RRE^O26`) answers a refill request the pharmacy sent first. The path is:
inbound `RDE^O25`, `REFRES^APSPES2` files it in APSP SURESCRIPTS REQUEST (#9009033.91), then
`ACCEPT^APSPES3` or `DENY^APSPES3` replies against the stored inbound message.

Generation stops at the first step: RPMS does not originate the inbound request, and we had none
that was not hand-written. `DENY^APSPES3(4,9001)`, called with no request on file, queued no
message (`DENY` quits when the order has no `SSRREQIEN`). `ACCEPT^APSPES3` was not run. A real or
simulated `RDE^O25` delivered to RPMS's HLO listener is what is needed to capture this.

## Expected acknowledgements

Read from the routines named. **Not run:** no ACK was sent to RPMS.

**Accept (commit) ACK**, on the same connection (`HLOCLNT`, `HLOCLNT1` `READACK`):
an MSH header and `MSA|CA|<MSH-10 of the message>`.

- MSA-2 must equal MSH-10 exactly, or the ACK is ignored.
- MSA-1 `CA` is success; any other code marks the message in error.

**Application response**, a separate message to RPMS's HLO listener, addressed to application
`APSP RPMS`: `ORP^O10`, version 2.5. The application entry names `ARSP^APSPES1`, which calls
`ARSP^APSPES11`.

| Field | Use |
|---|---|
| MSA-1 | `AA` means delivered; anything else is a failure |
| MSA-2 | the original MSH-10; `ARSP` takes `$P(MSA-2," ",2)` as the HLO message number |
| MSA-3 | text, written to the prescription's activity log on `AA` |
| NTE-3 | comments added to that log entry |
| ERR-8, ERR-5.2 | error text and denial reason when MSA-1 is not `AA` |

A missing MSA goes to `BADORP^APSPES4`.

## Things the listener should expect

- MSH-10 starts with a space (`| 2|`). Echo it unchanged.
- MSH-4 and MSH-6 come from HLO site parameters and the link
  (`^127.0.0.1:5026^DNS`, `8904^:19999^DNS`).
- RXO-24 carries the code system `RXNORM` with no code when the NDC has no RxNorm match.
- DG1-3 carries the ICD-10 code without its decimal point (`E119`).
- The cancel's ORC-3 relates-to component is empty here. RPMS fills it from the prescription's
  relates-to message ID (#52, field 9999999.45), which `ARSP` stores from an `AA` response.
