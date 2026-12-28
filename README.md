# HarborWren Ticketing Refactor and Migration

HarborWren Ferry Desk is an original, synthetic Ruby 3.3 / Rails 7.2 / PostgreSQL 16 ticketing monolith used as a medium-difficulty software engineering benchmark. The package is a complete refactor-and-migration task: task statement, runnable legacy starter, reference solution, a second correct implementation, six defective negative-control variants, an independently reviewable verifier, evidence and licence/provenance records.

Candidate task statement: [`TASK.md`](TASK.md). The task text and synthetic data are CC BY 4.0; original code is MIT; see [`PROVENANCE.md`](PROVENANCE.md), [`LICENSE`](LICENSE), [`DATA-LICENSE.md`](DATA-LICENSE.md), and [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

## Repository map

| Path | Contents |
| --- | --- |
| `starter/` | Pristine legacy monolith: old tables, old controllers/models/views, deterministic synthetic seed, Dockerfile, Gemfile.lock and 8-test baseline suite. It intentionally has no normalized tables and no `ticketing:*` rake tasks. |
| `TASK.md` | Candidate-facing brief, exact API/UI/database/migration/reconciliation contract and degree-of-freedom boundaries. |
| `reference/solution.patch` | Full reference solution patch against `starter/`. |
| `reference/alternate.patch` | A different correct implementation (`HarborOps` modules, advisory locks, per-row migration commits), also a full patch against `starter/`. |
| `reference/mutants/*.patch` | Six full negative-control patches; each fails the same verifier. |
| `verifier/core/run.rb` | Black-box core verifier: 9 groups / 159 checks. |
| `verifier/ui/run.mjs` | Playwright UI verifier for desktop 1280×800 and mobile 390×844: 40 checks. |
| `docs/evidence/` | Logs, JSON and screenshots produced by actual runs; index below. |
| `docs/licenses/` | Standard licence texts included for the gem/tool licence families. |

## Requirements and pinned environment

- Docker Engine with Compose v2 (the only requirement for the core workflow).
- Git (to apply full patches). A fresh clone is assumed in the commands below; run them from the repository root.
- Official `ruby:3.3-slim-bookworm` and `postgres:16` images, pinned by digest in `starter/Dockerfile` and `docker-compose.yml`. The image builds Bundler gems from the public `rubygems.org` lockfile; first build needs network, later builds reuse Docker cache.
- UI verification runs on the host and additionally needs Node 22, `npm ci` in `verifier/ui`, Playwright 1.66.1 and Chromium or Edge. It is not part of the Docker-only core workflow; the core verifier and all migration/reconcile checks run entirely in Docker.

Pinned resolved versions from the lockfile: Rails 7.2.4, Ruby 3.3.14 in the image, PostgreSQL 16, pg 1.7.1, Puma 8.2.1, minitest 5.27.0. All 67 gem versions and declared licence expressions are recorded in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`docs/evidence/ac5/gems.json`](docs/evidence/ac5/gems.json).

## Quick start and negative control on the starter

```sh
docker compose -p harborwren18914 build web
docker compose -p harborwren18914 up -d db
```

Baseline regression suite on the untouched legacy starter:

```sh
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && bin/rails test"
```

Expected: `8 runs, 56 assertions, 0 failures, 0 errors, 0 skips`, exit 0. Actual log: [`docs/evidence/ac1/starter-baseline.log`](docs/evidence/ac1/starter-baseline.log).

New-contract verifier on the same untouched starter (must fail):

```sh
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
```

Expected: exit 1. The starter lacks the six normalized tables, the confirm/cancel API, the migration/reconcile tasks, capacity admission and the new UI hooks, while its old pages still render. Actual result: **9 groups, 15 passed, 69 failed, exit 1**; see [`docs/evidence/ac1/starter-core.log`](docs/evidence/ac1/starter-core.log).

Note: `db:drop` may fail with “database is being accessed by other users” if another verifier or test process is using the same test database. Run the core suites one at a time and wait for each container to exit; UI uses the separate development database.

## Reference solution workflow

Start from a fresh clone. Apply the reference patch at the repository root, then run baseline, core and UI checks separately:

```sh
git apply reference/solution.patch

# 1. Legacy baseline suite (must remain green after the refactor)
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && bin/rails test"
# expected: 8 runs, 56 assertions, 0 failures, exit 0

# 2. New-contract core verifier
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
# expected: VERIFIER_SUMMARY groups=9 passed=159 failed=0, exit 0

# 3. UI verifier (uses the development database; reset it first)
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=development bin/rails db:drop db:create db:migrate db:seed"
docker compose -p harborwren18914 up -d --wait web
# on the host: install Node dependencies once, then run the Playwright script
(cd verifier/ui && npm ci)
BASE_URL="$HOST_BASE_URL" PW_CHANNEL=msedge SCREENSHOT_DIR=docs/evidence/ac3 node verifier/ui/run.mjs
# expected: UI_SUMMARY passed=40 failed=0, exit 0
```

`HOST_BASE_URL` is the origin on which the published compose web port (3000) is reachable from the host. `PW_CHANNEL=msedge` uses an installed Edge; omit it to use a bundled Chromium after `npx playwright install chromium`, or set another installed Playwright channel. The script writes the eight reference screenshots to `docs/evidence/ac3/` when `SCREENSHOT_DIR` is set; [`ui-1280-confirmed.png`](docs/evidence/ac3/ui-1280-confirmed.png) is one of them. The UI script needs clean seeded development data because it creates orders on `HW-201` and `HW-202`; reset the development database before each run as shown.

The compose web command binds Puma to the Docker service name `web`, and the health check uses that name; it sets `RAILS_DEVELOPMENT_HOSTS=web` so Rails accepts the health request. The documented reference workflow and the clean-clone core runs use this bind; the host UI verification was run against the reference server on the published port. If a local DNS configuration cannot resolve the service name `web` inside its own container, use a local compose override with another reachable bind name; no numeric loopback literal is embedded in the repository.

Return to the pristine starter after experiments:

```sh
git checkout -- starter
git clean -fd starter
```

Expected evidence for this reference run is checked into [`docs/evidence/ac3/reference-core.log`](docs/evidence/ac3/reference-core.log), [`docs/evidence/ac3/reference-ui.log`](docs/evidence/ac3/reference-ui.log), [`docs/evidence/ac1/solution-baseline.log`](docs/evidence/ac1/solution-baseline.log), and the screenshots. Artifact sizes and hashes are recorded in [`docs/evidence/ac5/checksums.sha256`](docs/evidence/ac5/checksums.sha256).

## Alternate correct implementation

Reset the starter as above, then apply `reference/alternate.patch` and use the same baseline/core/UI commands. It deliberately differs from the reference: `HarborOps::Invoice` value object instead of `Ticketing::FareCalculator`; `HarborOps::Order`-style models on the same required tables; transaction-scoped PostgreSQL advisory locks instead of row locks; per-row committed importer transactions with the cursor stored in `migration_runs`; separate `Audit` and `LegacyJson` classes. It passes the same verifier: core 159/159 and UI 40/40, baseline 8 runs / 56 assertions. Evidence: [`docs/evidence/ac4/alternate-core.log`](docs/evidence/ac4/alternate-core.log), [`docs/evidence/ac4/alternate-ui.log`](docs/evidence/ac4/alternate-ui.log), [`docs/evidence/ac4/alternate-baseline.log`](docs/evidence/ac4/alternate-baseline.log).

## Negative controls (mutants)

Every mutant is a full patch against the pristine starter and must exit 1 from the same core verifier. Reset the starter between variants:

```sh
git checkout -- starter && git clean -fd starter
git apply reference/mutants/02-migration-not-idempotent.patch
docker compose -p harborwren18914 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
# expected: exit 1; see docs/evidence/ac4/mutants/02-migration-not-idempotent.log
```

Variants: `01-double-pricing`, `02-migration-not-idempotent`, `03-partial-order-and-dropped-issues`, `04-missing-constraints`, `05-adapter-wrong-types`, `06-callback-double-posting`. Their defect descriptions and observed failures are in [`reference/mutants/README.md`](reference/mutants/README.md) and [`docs/evidence/ac4/mutants.json`](docs/evidence/ac4/mutants.json). Each was actually run against the same verifier; all exited 1 with targeted assertion failures, not crashes or setup errors.

## Fresh-volume reproducibility

The core verifier can be repeated from empty PostgreSQL volumes in a clean copy of the repository with the solution patch applied. The saved evidence [`docs/evidence/ac2/`](docs/evidence/ac2/) contains two fresh-volume logs and a JSON summary comparing exit codes and normalized verifier-result hashes. The verifier itself also includes a real interruption test: it holds a row lock on the third legacy source row while a child migration runs with batch size 2, waits until the first checkpoint commits, kills the child, checks for complete orders only, then resumes to completion. No synthetic result is substituted for a run.

Reproduce one fresh-volume round after applying a solution patch (run from the clean clone):

```sh
docker compose -p harborwren18914ac2 down -v --remove-orphans
docker compose -p harborwren18914ac2 build web
docker compose -p harborwren18914ac2 up -d db
docker compose -p harborwren18914ac2 run --rm web bash -lc \
  "RAILS_ENV=test bin/rails db:drop db:create db:migrate db:seed && RAILS_ENV=test bundle exec ruby /verifier/core/run.rb"
```

Repeat after `down -v` for a second fresh-volume run; the normalized verifier results are identical.

## What the verifier establishes

`verifier/README.md` describes every group. In summary: black-box HTTP and DOM checks for v0/v1 golden payloads, status transitions, integer-floor pricing, zero-total and capacity boundaries, idempotent replay and state conflicts; native-SQL database constraint probes; a real hard-kill/resume migration test plus raw-payload/version/constraint isolation; reconciliation that must fail on fresh, partial, mismatched-ledger, component, posting, over-capacity and unaccounted-legacy states; DOM-based regression checks; SQL SELECT count bounds (≤8 on manifest and settlement, stable as order rows grow); threaded concurrent confirm/cancel/replay/duplicate-create/capacity races against PostgreSQL; and a snapshot proving all legacy `bookings` columns and `ledger_entries` rows are unchanged.

## Evidence index

- [`docs/evidence/ac1/`](docs/evidence/ac1/) — starter and reference legacy baseline logs; starter negative-control verifier log.
- [`docs/evidence/ac2/`](docs/evidence/ac2/) — two empty-volume reference core runs, normalized result hashes and summary.
- [`docs/evidence/ac3/`](docs/evidence/ac3/) — reference core/UI logs, eight reference UI screenshots, and the independent design-review summary.
- [`docs/evidence/ac4/`](docs/evidence/ac4/) — alternate baseline/core/UI logs, alternate screenshots, six mutant logs and `mutants.json`.
- [`docs/evidence/ac5/`](docs/evidence/ac5/) — exact gem inventory and artifact checksums.

## Known boundaries

- This is a synthetic training/evaluation fixture, not a production ticketing system; no real payment, email/SMS, authentication, deployment or production data migration is included.
- The independent design review was performed by separately prompted AI reviewer contexts (one for the initial expected matrix, another for verifier audit); it is disclosed as AI-context review, not a named human engineer sign-off. The current public review summary and its snapshot hashes are in [`docs/evidence/ac3/design-review-summary.md`](docs/evidence/ac3/design-review-summary.md).
- The reference and alternate use the supplied Docker/PostgreSQL/Playwright tooling. If a future environment resolves different gem versions or cannot pull the official images, rerun after refreshing `Gemfile.lock`; do not treat this evidence as covering changed dependencies.
- The migration tests use the fixed synthetic source fixtures plus three injected probe rows (cleaned up afterwards). They do not claim exhaustive coverage of arbitrary legacy histories; verifier/README.md lists the observed scope boundaries.
