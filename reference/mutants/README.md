# Negative-Control Mutants

Each patch in this directory applies to the pristine `starter/` baseline (not incrementally to the reference patch) and introduces one defect class. They were executed against the same `verifier/core/run.rb`; every run exited 1. Full logs: `docs/evidence/ac4/mutants/`; machine-readable summary: `docs/evidence/ac4/mutants.json`.

| Patch | Defect class | Intended rejection (non-exhaustive) |
| --- | --- | --- |
| `01-double-pricing.patch` | A second float-rounded pricing formula writes order/component totals on create while the shared integer formula is still used by the response. | Non-divisible 2050 cents at 25% stores 1537 instead of 1538; create price check, component check, old-detail shape and reconcile fail. |
| `02-migration-not-idempotent.patch` | Migration resets the cursor on every invocation and no longer skips already migrated rows. | Resume/rerun turns valid references into `constraint_violation` issues; source accounting, exact issue map, rerun count and reconcile fail. |
| `03-partial-order-and-dropped-issues.patch` | Migrator commits orders without their legs and discards row errors instead of writing `migration_issues`. | Half-orders fail structural/legacy payload checks; missing bad-row accounting fails migration and reconcile. |
| `04-missing-constraints.patch` | Database check constraints and passenger/sailing foreign keys are removed from the new tables. | Native-SQL probes for version/status/amounts/identity/FKs/legs/components/postings/updates/legacy keys accept invalid writes; schema groups fail. |
| `05-adapter-wrong-types.patch` | Legacy v0 adapter emits `schema_version: 1` and integer fares/total instead of v0 strings. | Golden v0 deep comparison, status-change detail and new-order legacy shape fail, while migration and reconcile still pass. |
| `06-callback-double-posting.patch` | A model `after_update` callback mirrors status changes into a second posting and the one-per-kind unique index is removed. | Sequential and concurrent confirm/cancel produce duplicate postings; posting counts, replay checks, concurrency and reconcile fail. |

To run one mutant:

```sh
git checkout -- starter && git clean -fd starter
git apply reference/mutants/01-double-pricing.patch
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
git checkout -- starter && git clean -fd starter
```

The failures are intentional and are not evidence of a working reference implementation; use `reference/solution.patch` for the positive case.
