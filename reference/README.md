# Reference Implementations

All patches in this directory are full patches against the `starter/` baseline tree in this repository. Apply them from the repository root to the pristine starter (for example after `git checkout -- starter && git clean -fd starter`), then run the commands in the top-level `README.md` or `verifier/README.md`.

| File | Purpose | Expected verifier result |
| --- | --- | --- |
| `solution.patch` | Reference solution: `Ticketing::*` services, integer-cent `FareCalculator`, explicit row-lock transactions, batch migrator with savepoints, legacy payload adapter and reconciler. | Core 159/159, UI 40/40, baseline 8/8 runs and 56/56 assertions. |
| `alternate.patch` | Different correct implementation: `HarborOps::*` models/services, transaction-scoped advisory locks, per-row importer transactions, separate `Invoice`/`LegacyJson`/`Intake`/`Transition`/`Audit` classes. It shares only the required database schema and external contract. | Same core 159/159 and UI 40/40, baseline 8/8 runs. |
| `mutants/*.patch` | Six deliberately defective variants used as negative controls. Each must be rejected by the same verifier. | Exit 1 with failures in the relevant groups; see `mutants/README.md` and `docs/evidence/ac4/mutants/`. |

The patches contain no generated logs, temporary secrets or runtime cache. Their paths are `a/starter/...` and `b/starter/...`, matching `git apply` from the repository root.

Example:

```sh
git apply reference/solution.patch
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
git checkout -- starter && git clean -fd starter
```

The reference and alternate are intentionally different in module boundaries, locking strategy and migration transaction granularity; the verifier only depends on HTTP/database/task contracts. The verified evidence logs are under `docs/evidence/ac4/`.
