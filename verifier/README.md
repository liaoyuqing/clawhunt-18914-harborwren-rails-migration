# Verifier

The verifier is black-box: it never imports reference classes. It drives HTTP routes, rendered `data-test` hooks, SQL constraints and the documented rake tasks, and measures SQL SELECT counts with ActiveSupport notifications. It is split into a core Ruby suite (9 groups, 159 checks against the reference and alternate solutions) and a Playwright UI suite (40 checks at two viewports).

## Core suite

Run from the Docker web container with a fresh, seeded test database (the solution patch must be applied):

```sh
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
```

It prints `VERIFIER_SUMMARY`, one `GROUP` line per group, failure detail lines, and a final `VERIFIER_RESULT_JSON:` line; exit code is 0 only when every group passes. Global `HARBORWREN_APP` points at the Rails app directory (set to `/app` in the compose container; the script falls back to `../../starter` when run from the repository).

Groups and what they establish:

| Group | Focus |
| --- | --- |
| `schema_constraints` + `schema_constraints_extended` | 41 native-SQL constraint probes: invalid versions/statuses/amounts, identity checks, FKs, unique keys, posting signs and per-kind uniqueness, component/leg/migration-run/migration-issue constraints, plus cross-table `legacy_booking_id` checks. |
| `legacy_migration_and_resume` | Fresh/partial reconcile must fail; a row-lock pause on the third source row proves the first checkpoint is committed while the next batch/row blocks; a hard kill leaves two complete orders; resume finishes with cursor 16, 8 migrated, 8 issues, completed status; re-run adds nothing; invalid batch exits non-zero; raw-payload precedence, version mismatch and post-parse constraint failure are isolated. |
| `compatibility_and_api` | v0/v1 golden payload deep equality and JSON types, status and amount changes through confirm/cancel, old detail API for migrated/new rows, rails-only integer pricing, idempotent replay, state conflicts, zero-total and create validation. |
| `reconcile` | Exact accounting after API flows; one-cent tampering of confirm posting, cancel posting and fare component; over-capacity sailing; unaccounted legacy row; each is detected with exit 1, `ok: false`, an error list and the affected check false, then restored to exit 0. |
| `capacity_and_zero_total` | Sequential capacity fill and 409 overflow; zero-total create/confirm/cancel with zero-amount postings. |
| `query_bounds_and_regression` | Booking/manifest/settlement markup hooks via DOM parsing; manifest and settlement each at most 8 SELECTs; manifest SELECT count stable from one to seven active orders; rendered counts and rows. |
| `concurrency` | Four-way same/different operation confirm and cancel races, mixed confirm-vs-cancel linearizability, four-way same-reference create, and concurrent capacity admission. Uses four real threads with independent DB connections against the Rack stack (not a mocked sequential loop). |
| `legacy_archive_immutability` | Every column of `bookings` and every row of `ledger_entries` is identical before and after the full run. |

A correct solution must also keep `bin/rails test` (8 runs, 56 assertions) green; the core suite intentionally does not invoke the baseline test runner, so both commands are run in the evidence set.

## UI suite

Build host dependencies once: Node 22, Playwright 1.66.1 (run `npm ci` in this directory) and Chromium or Edge. The Playwright script assumes clean seeded development data because it creates orders on `HW-201` and `HW-202`; do not run it immediately after the core suite against the same database without resetting or using separate databases. In the compose setup the core suite uses `harborwren_test` and UI uses `harborwren_development`:

```sh
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=development bin/rails db:drop db:create db:migrate db:seed"
docker compose -p harborwren18914 up -d --wait web
# from the host; HOST_BASE_URL is the published origin of port 3000
(cd verifier/ui && npm ci)
BASE_URL="$HOST_BASE_URL" PW_CHANNEL=msedge SCREENSHOT_DIR=docs/evidence/ac3 node verifier/ui/run.mjs
```

Set `PW_CHANNEL` to an installed browser channel (for example Edge) or omit it after installing Playwright's bundled Chromium with `npx playwright install chromium`. The repository does not hardcode a host loopback address. When the script is run from the repository root as above, screenshots land in `docs/evidence/ac3/`. The compose web service sets `RAILS_DEVELOPMENT_HOSTS=web` so its health check on the service name succeeds.

Each viewport (`1280x800` and `390x844`) runs the full keyboard flow: create a held order through the API with a 25% discount that floors at 512 cents, verify `USD 15.38`, press Tab to the confirm button and Enter, check the flash and canonical status, check button visibility, verify the cancel form has a fresh distinct `operation_id`, cancel via the keyboard, and check the confirm/cancel rows via `data-kind`, `data-operation-id`, `posting-kind` and `posting-amount`. Manifest seats and held/confirmed counts are compared relative to their pre-create values; booking, manifest and settlement pages are each checked for horizontal overflow with the root no longer masking overflow. Screenshots are written only when `SCREENSHOT_DIR` is set.

## What this verifier does not do

It does not prove human engineering judgement or production migration safety. Concurrency tests run in-process threads against the Rack stack with real PostgreSQL transactions rather than a separate Puma process; this exercises blocking row locks and independent database connections, but it is not a load test. It checks seeded fixtures and three injected migration rows, not arbitrary histories. Independent design review was performed by isolated AI reviewer contexts and is documented in `docs/evidence/ac3/design-review-summary.md`; it is not a named human sign-off.
