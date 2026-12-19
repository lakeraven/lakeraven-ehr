# ADR 0021: A source-neutral migration run lives in the engine; source-system mappings stay outside it

**Status:** Accepted on 14 Dec 2026, by the owner's decision.
**Date:** 2026-12-14
**Supersedes:** ADR 0003 (data migration ETL suite stays archived, not ported)
**Decides:** where the code that moves a clinic's records from another system into RPMS lives, and what must stay out of the engine

## Context

ADR 0003 kept the predecessor app's migration suite archived and said each future migration should be a new, customer-specific tool in its own repository. Its reasons were that no migration was active, that the suite's mappings fitted one source vendor's data model, and that the generic part (extract, load, reconcile, roll back) was quicker to rebuild than to port.

Two of those reasons have changed, and one still holds:

- **Every clinic that moves to Lakeraven EHR brings records from somewhere.** Migration is part of every switching go-live (#178), not a one-off. A per-customer tool would rebuild the same validation, reconciliation and rollback for each clinic, and each copy would be checked separately on a hard surface.
- **The steps that make a migration safe do not depend on the source.** Validating rows, loading through the engine's gateways, reconciling counts for each entity type, auditing a sample, accounting for records left out of scope, recording sign-off and rolling back with provenance are the same whichever system the records came from. These are also the steps where a mistake writes a wrong patient record, so they are the ones worth building and reviewing once.
- **Source-specific mapping still does not belong in the engine.** That was ADR 0003's real concern, and this ADR keeps it.

## Decision

1. **The engine owns a migration run.** It takes a source extract in a neutral, documented shape (CSV for each entity type first), validates it, loads it through the existing engine gateways, reconciles what landed against the source, records sign-off, and can be rolled back. A dry run validates without writing. #1336 specifies it.
2. **The neutral extract shape is the seam.** The engine defines and documents the columns it accepts for each entity type. It knows nothing about any source system's schema.
3. **Source-system mappers live outside the engine.** A mapper turns one source system's export into the neutral shape. It lives in lakeraven-integrations, or in a customer repository when it uses customer-specific configuration. A mapper never writes to RPMS. Only the engine's run does.
4. **Loads use the gateways and nothing else.** There are no direct FileMan writes. A patient load reuses registration matching, so a migration never creates a patient blindly.
5. **Fail closed.** A row that cannot be validated is rejected and reported by field and row number, not loaded. A reconciliation that cannot account for every source record does not pass. A run without recorded sign-off is not ready for cutover. A lookup that fails is reported as "could not determine" and is never taken as a match.
6. **Rollback prefers history.** Wherever RPMS keeps history, rollback marks records entered-in-error instead of deleting them, and it records provenance naming the rollback.
7. **No PHI in logs or errors.** Errors and logs name the field and a run-local row number, never the patient. A source key can itself be an identifier such as a medical record number, so raw source keys appear only in the reconciliation and sample-audit reports, which are access-controlled like any other patient data.

## Consequences

### Positive

- Every switching clinic gets the same tested reconcile, sign-off and rollback path, and the hard-surface review happens once.
- Adding a new source system means writing a mapper to the neutral shape. The engine and its review are unchanged.
- The engine still carries no vendor schema, which was ADR 0003's aim.

### Negative

- The neutral extract shape becomes a contract. Changing it means versioning it and updating every mapper.
- The engine carries migration code between migrations, when no clinic is switching.
- The archived predecessor suite is still only a reference. Its mappings have to be rewritten as an outside mapper if that source system comes up again.

## Alternatives rejected

- **Keep ADR 0003 (a tool per customer, built from scratch).** Rejected. It rebuilds the safety-critical steps for each clinic and reviews each copy separately.
- **Port the predecessor suite whole, mappings included.** Rejected. It puts one vendor's schema in the engine.
- **A dedicated migration repository for the run itself.** Rejected. The run has to load through the engine's gateways and registration matching, so moving it out would mean either duplicating them or publishing them as an API for the sake of one consumer.

## References

- ADR 0003 (superseded)
- #1336 data migration run; #178 go-live playbook; #290 scanned documents
