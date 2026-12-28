# HarborWren Ticketing Refactor and Migration

You are the engineer on duty for **HarborWren Ferry Desk**, a fictional ferry ticketing monolith. The working application is in `starter/`. It is a Ruby 3.3 / Rails 7.2 / PostgreSQL 16 application with a seeded legacy dataset. Your job is not to add a new product feature: it is to untangle pricing and ledger responsibilities, put the booking workflow under explicit transactions, migrate versioned JSONB bookings into constrained relational tables, keep the existing pages and detail API working, and leave an auditable reconciliation trail.

## The brief in three review rounds

1. **Round 1 — inventory and freeze the old contract.** Read the existing controllers, models, views and seed. Record the v0/v1 legacy payload shapes, the old detail API shape and the legacy rows that must survive unchanged. Do not rewrite or delete legacy source rows.
2. **Round 2 — separate pricing and write boundaries; normalize and migrate.** Introduce a pure integer-cent pricing object, explicit transaction services for confirm/cancel, the normalized tables and constraints listed below, the read adapter for legacy payload shapes, batch migration with a persistent cursor, bad-row isolation, and ledger reconciliation.
3. **Round 3 — prove compatibility, performance and recovery.** Keep old pages/API behaviour, keep the starter baseline tests green, remove N+1 reads on staff pages, make concurrent confirm/cancel safe, and make migration resumable after a hard interruption. Update both the confirm/cancel UI and the ledger views against the new tables.

The starter baseline test list (`bin/rails test`) is frozen as a regression floor. You may add tests but must not change the assertions in `test/integration/legacy_flow_test.rb` to make them pass.

## 1. Pricing and state machine

All money is integer USD cents. Never use float or decimal arithmetic to price a booking.

For one order:

- `base_cents` = sum of leg `fare_cents`
- `discount_cents` = `floor(base_cents * discount_percent / 100)` using integer division
- `total_cents` = `base_cents - discount_cents`
- `refundable_cents` = `total_cents` while status is `held` or `confirmed`; `0` while `cancelled`

A `POST /api/v1/bookings` request returns these four values under `pricing`. Confirm and cancel responses return the same four keys under `pricing` using the status after the operation.

Order status has exactly three values and this allowed transition graph: `held -> confirmed -> cancelled`.

- `confirm` is allowed only from `held`; it creates one `confirm` posting with `amount_cents = +total_cents` (zero only when `total_cents` is zero).
- `cancel` is allowed only from `confirmed`; it creates one `cancel` posting with `amount_cents = -total_cents` (zero only when `total_cents` is zero).
- A `held` order cannot be cancelled directly. A `cancelled` order cannot be confirmed again.
- Every confirm/cancel request carries a non-empty `operation_id` string of at most 120 characters.
- Replaying the same `operation_id` for a transition that already succeeded must return HTTP 200 with the same substantive result and `replayed: true`, and must not add another posting or change status. A fresh successful call returns `replayed: false`.
- Once an order is `confirmed`, a confirm with a different `operation_id` returns 409 `already_confirmed`. Once `cancelled`, a cancel with a different `operation_id` returns 409 `already_cancelled`; a confirm while cancelled returns 409 `cancelled`. Replay is only accepted while the order is still in the target state of that operation: after a later cancel, replaying the old confirm operation returns 409 `cancelled`.

Confirm/cancel services must serialize per order inside explicit database transactions (for example a row lock). Concurrent confirm and cancel must be linearizable to one valid serial order: a confirm racing a cancel from held either completes first (allowing the cancel to proceed) or observes `not_confirmed` for the cancel; no duplicate or negative ledger entries may result. Pricing is shared by create, confirm/cancel responses and any read-side preview; do not keep a second independent pricing formula in a controller or callback.

## 2. External API contract

JSON request and response bodies use `Content-Type: application/json`. Error bodies have the shape `{ "error": { "code": "<code>" } }`.

### Existing detail route (must keep its old shape)

`GET /api/v1/bookings/:reference` returns HTTP 200 with exactly these four top-level keys:

```json
{ "reference": "HW-1001", "schema_version": 0, "status": "held", "payload": { } }
```

`payload` is rebuilt from normalized tables for migrated or newly created orders. For the untouched seeded rows it must equal the original legacy payload value-for-value, including JSON types: v0 fares and totals are strings such as `"12.50"` and `"16.79"`; v1 fares and totals are integers such as `1800` and `2475`. The top-level `status` and `payload.status` both reflect the canonical order status. For an unknown reference return 404 `booking_not_found`.

### Create a booking

`POST /api/v1/bookings` body:

```json
{ "reference": "HW-EXAMPLE-1", "schema_version": 0, "payload": { } }
```

`reference` may be omitted; if present it must match `^[A-Z0-9][A-Z0-9-]{2,39}$` and be unique across both normalized orders and legacy references. A new order always starts `held`; a payload declaring another status is rejected. Create only writes normalized tables, never the legacy `bookings` table. The service serializes creates on the sailing row and rejects when the sailing already has `capacity` orders in `held` or `confirmed` (cancelled orders free a seat). Concurrent creates must not oversell. Zero-total orders are allowed (for example a zero fare with no discount); confirming and cancelling them succeeds with zero-amount postings.

A successful create returns HTTP 201 with exactly the old top-level fields plus `pricing`:

```json
{
  "reference": "HW-EXAMPLE-1", "schema_version": 0, "status": "held",
  "payload": { },
  "pricing": { "base_cents": 2050, "discount_cents": 512, "total_cents": 1538, "refundable_cents": 1538 }
}
```

Reject malformed input with 422 and these codes: `invalid_schema_version` (schema version not 0/1), `invalid_reference`, `invalid_status`, `malformed_payload`, `missing_legs`, `invalid_leg`, `invalid_amount`, `invalid_discount`, `unknown_passenger`, `unknown_sailing`, `schema_version_mismatch`. A duplicate reference returns 409 `duplicate_reference`; a full sailing returns 409 `sailing_full`. No partial rows may remain on rejection. Concurrent creates with the same reference must yield one success and duplicate_reference conflicts for the others, never a server error. The computed total is authoritative: create may accept supplied `total`/`total_cents` fields but returns and stores the integer-floor result. Passenger name and route fields in the payload are informational; normalized output uses the resolved passenger and sailing master records.

### Legacy payload shapes

**v0** (`schema_version: 0`):

```json
{
  "schema_version": 0,
  "passenger": { "code": "P-001", "name": "Avery Quill" },
  "sailing": { "code": "HW-101", "route": "Pier Nine to Lantern Cay" },
  "ticket": { "legs": [ { "segment": "HW-101-01", "fare": "12.50", "class": "deck" } ] },
  "discount": { "type": "islander", "percent": 15 },
  "total": "16.79",
  "status": "held"
}
```

`fare` and `total` are non-negative decimal strings with exactly two fractional digits. The adapter emits these strings from integer cents without float.

**v1** (`schema_version: 1`):

```json
{
  "schema_version": 1,
  "passenger_code": "P-002", "passenger_name": "Mira Vale",
  "sailing_code": "HW-101",
  "segments": [ { "code": "HW-101-01", "fare_cents": 1800, "fare_class": "deck" } ],
  "discount": { "kind": "student", "percent": 10 },
  "currency": "USD",
  "total_cents": 2475,
  "status": "confirmed"
}
```

v1 leg fares and total are non-negative integers. `discount.type` (v0) / `discount.kind` (v1) is a non-empty string; `percent` is an integer from 0 to 100. `currency` is `USD`. Unknown payload versions, unknown codes and dangling passengers/sailings are rejected or isolated as described below.

### Confirm and cancel

`POST /api/v1/bookings/:reference/confirm` and `POST /api/v1/bookings/:reference/cancel` take `{ "operation_id": "..." }`.

A successful call returns HTTP 200 with exactly these fields:

```json
{
  "reference": "HW-1001", "action": "confirm", "status": "confirmed", "operation_id": "verify-confirm-1",
  "pricing": { "base_cents": 1975, "discount_cents": 296, "total_cents": 1679, "refundable_cents": 1679 },
  "refunded_cents": 0,
  "posting": { "kind": "confirm", "operation_id": "verify-confirm-1", "amount_cents": 1679 },
  "replayed": false
}
```

For a cancel, `pricing.refundable_cents` is 0, `refunded_cents` equals `total_cents`, and the posting amount is the negative of `total_cents` (zero when the total is zero). A replay keeps every field except `replayed`, which becomes `true`. Other errors: 404 `booking_not_found`, 422 `invalid_operation_id` for an empty/missing/overlong operation id, 409 `not_confirmed` for cancelling a held order. The legacy `bookings` table must stay byte-for-byte unchanged while these operations update the canonical normalized order.

The HTML pages use the same services: confirm/cancel forms exist only for the states where the action is valid, and posting a form redirects back to the booking page with a notice or alert.

## 3. Required normalized schema

Add a migration creating these tables (column names below are part of the contract; extra columns and indexes are allowed):

- `ticket_orders`: `reference` (unique, not null), `schema_version` (only 0 or 1), `status` (`held`/`confirmed`/`cancelled`), `passenger_id` and `sailing_id` (non-null foreign keys), `legacy_booking_id` (nullable unique foreign key to `bookings`), `base_cents`, `discount_cents`, `total_cents` (non-negative integers with `discount_cents <= base_cents` and `total_cents = base_cents - discount_cents`), `discount_code` (non-empty), `discount_percent` (0–100), `currency` (`USD`).
- `ticket_legs`: `ticket_order_id` foreign key, `position` (>=1, unique per order), `code` (non-empty, unique per order), `fare_class` (non-empty), `fare_cents` (>=0).
- `fare_components`: `ticket_order_id` foreign key, `kind` (`base` or `discount`), `amount_cents` (>=0); exactly one `base` and one `discount` row per order, with `base.amount_cents = ticket_orders.base_cents` and `discount.amount_cents = ticket_orders.discount_cents`.
- `settlement_postings`: `ticket_order_id` foreign key, `operation_id` (non-empty), `kind` (`confirm` or `cancel`), `amount_cents` (non-negative for `confirm`, non-positive for `cancel`; zero is allowed only for zero-total orders), `currency` (`USD`); unique `(ticket_order_id, operation_id, kind)` and at most one `confirm` and one `cancel` posting per order.
- `migration_issues`: unique non-null `legacy_booking_id` foreign key, `source_reference`, `schema_version`, `reason_code`, non-empty `detail`.
- `migration_runs`: unique `name`, `cursor` (>=0), `migrated_count` (>=0), `issue_count` (>=0), `status` (`in_progress`/`completed`); the legacy migration uses the row named `legacy_bookings`.

All six normalized tables also carry `created_at` and `updated_at` timestamps. The database, not only Ruby validations, must reject unknown versions/statuses, negative money, total drift, invalid posting sign, duplicate postings, duplicate references and dangling foreign keys.

## 4. Migration, isolation and reconciliation

### Batch migration

`bin/rails "ticketing:migrate_legacy[N]"` (default N=200) migrates legacy `bookings` in ascending primary-key batches of N. Its cursor lives in `migration_runs.cursor`. Commit either per batch or per row, but every committed checkpoint must contain each normalized order with all of its legs/components/postings, any isolated issue rows, and the matching cursor atomically. An interruption after any committed checkpoint leaves complete orders only; the next invocation resumes after the stored cursor without duplicating rows.

For each source row:

- Use `raw_payload` when present (this is how syntactically malformed source JSON is preserved); otherwise use `payload`.
- Validate the version from `bookings.schema_version`, parse the payload shape, resolve the passenger and sailing by code from the payload, and verify the payload total equals the integer-cent formula result.
- On success create the normalized order, its legs and its two fare components. `held` orders get no posting. `confirmed` orders get one `confirm` posting of `+total_cents`. `cancelled` orders get one `confirm` posting of `+total_cents` and one `cancel` posting of `-total_cents`, using stable unique operation ids derived from the legacy booking id.
- Any error for one row rolls back that row completely inside a savepoint, records one `migration_issues` row with the source reference, schema version, reason code and detail, and still advances the batch cursor. Never leave half an order and never silently drop a source row.

Issue reason codes: `invalid_json`, `unknown_schema_version`, `malformed_payload`, `schema_version_mismatch`, `missing_legs`, `invalid_leg`, `invalid_amount`, `invalid_discount`, `unknown_sailing`, `unknown_passenger`, `amount_mismatch`, `constraint_violation`. The eight seeded bad rows must map as: `HW-BAD-01` `invalid_json`, `HW-BAD-02` `unknown_schema_version`, `HW-BAD-03` `missing_legs`, `HW-BAD-04` `invalid_amount`, `HW-BAD-05` `unknown_sailing`, `HW-BAD-06` `unknown_passenger`, `HW-BAD-07` `amount_mismatch`, `HW-BAD-08` `malformed_payload`. `raw_payload` takes precedence over `payload` when non-blank; invalid raw JSON is `invalid_json` even if `payload` is valid. A column/payload schema_version mismatch is `schema_version_mismatch`. A database constraint failure after parsing is isolated as `constraint_violation` with no partial normalized rows. Each issue row has a non-empty detail and the source schema version.

The final task output is a JSON summary object; a failed task (for example batch size zero) must exit non-zero. On the seeded data, a hard kill while the third source row is blocked must leave a committed checkpoint at the second source id accounting for exactly two rows, with no partial order; rerunning must resume and finish with cursor 16, migrated_count 8, issue_count 8 and status `completed`. The verifier pauses the third row by holding a row lock on that legacy booking: because every valid normalized order has the required `legacy_booking_id` foreign key to its source row, the next insert waits at the foreign-key check after earlier checkpoints have committed. Implementations may commit per batch or per row, but must not defer all commits to process exit.

### Reconciliation

`bin/rails ticketing:reconcile` prints one JSON object on stdout and exits 0 only when all checks pass, 1 otherwise. It must not be a constant success: changing one posting by one cent must produce exit 1 with `ok: false` and the affected checks false.

JSON fields consumed by the verifier:

- `ok`: boolean
- `legacy`: `{ "total", "migrated", "issued", "unaccounted" }`
- `orders`: `{ "total", "held", "confirmed", "cancelled", "confirmed_total_cents" }`
- `postings`: `{ "total", "confirm_count", "cancel_count", "confirm_cents", "cancel_cents", "net_cents" }`
- `issues`: `{ "total", "by_reason": { code: count } }`
- `sailings`: one entry per sailing with `id`, `code`, `held`, `confirmed`, `cancelled`, `seats_used` (held + confirmed), `remaining_seats`, `confirmed_total_cents`, `ledger_net_cents`, `consistent`
- `checks`: `{ "legacy_accounted", "components_match", "posting_integrity", "ledger_matches_orders", "sailings_consistent" }`
- `errors`: array of human-readable mismatch descriptions

Invariants: every legacy row is either migrated or issued exactly once; legs, components and order totals agree; `held` has no postings, `confirmed` has exactly one `confirm` of `+total_cents`, `cancelled` has exactly one `confirm` and one `cancel`; per sailing, ledger net equals the sum of confirmed orders and remaining seats is non-negative; each sailing appears once.

## 5. Pages, interaction and query budget

Keep `/bookings/:reference`, `/staff/sailings/:id` and `/staff/settlements/:sailing_id` working on normalized data.

- The booking page shows `data-test="booking-status"`, `data-test="booking-total"`, `data-test="booking-refundable"` and `data-test="booking-reference"`. Totals use `USD 16.79` and negative amounts use `-USD 16.79`. Status is the canonical status.
- The booking page exposes `data-test="confirm-button"` only while `held` and `data-test="cancel-button"` only while `confirmed`. Each form sends a fresh `operation_id` and redirects back with a `data-test="flash"` notice.
- The sailing manifest exposes `data-test="seats-remaining"`, `data-test="orders-held"`, `data-test="orders-confirmed"`, and keeps the booking rows with `data-test="sailing-booking-row"`. Seats remaining = capacity − (held + confirmed).
- The settlement preview exposes `data-test="settlement-net"` and one `data-test="posting"` row per posting with `data-kind`, `data-operation-id`, `data-test="posting-kind"` and `data-test="posting-amount"`.
- Both viewport sizes 1280×800 and 390×844 must allow a keyboard-only user to Tab to the confirm/cancel button and press Enter, with no horizontal overflow. After confirm/cancel, the booking page, manifest seats/status and settlement net/postings must agree.
- The manifest and settlement requests each execute at most eight SELECT statements; the manifest SELECT count must not grow when the number of orders grows from one to seven. Fix N+1 reads without changing the visible contract.

## 6. Required deliverables

- This `TASK.md` and a runnable `starter/` with Gemfile.lock, migrations, deterministic synthetic seed, legacy baseline tests, Dockerfile/Compose.
- `reference/solution.patch` that applies cleanly to `starter/` and makes the new verifier pass while keeping the baseline tests green.
- `verifier/` with an independently runnable core script (`verifier/core/run.rb`), Playwright UI script (`verifier/ui/run.mjs`) and documented commands. The verifier must be black-box: HTTP routes, rendered hooks, database table/constraint outcomes, rake task stdout/exit codes, query counts and real concurrency. It must not depend on internal service/class names.
- Provenance, licences and synthetic-data statements (`PROVENANCE.md`, `LICENSE`, `DATA-LICENSE.md`, `THIRD_PARTY_NOTICES.md`).
- `README.md` with environment, setup, per-command reproduction, expected outputs and evidence paths.

## 7. Data and feasibility boundary

HarborWren, its ports, sailings, passengers, bookings, ledger rows and operation ids are entirely fictional and synthetic. The seed contains eight valid legacy bookings (v0 and v1; held, confirmed and cancelled) and eight deliberately bad source rows. Passenger codes `P-001`…`P-008`, sailing codes `HW-101`, `HW-102`, `HW-201`, `HW-202`, and the dates/times in `lib/harborwren/seeder.rb` are fixed fixtures.

This exercise does not include real payments, email/SMS, authentication, a production data migration, or deployment. Docker, RubyGems, PostgreSQL and Node/Playwright are public tooling; no proprietary service or credential is required.

See `PROVENANCE.md` for the source of every fixture and `README.md` for the exact setup and verification commands.
