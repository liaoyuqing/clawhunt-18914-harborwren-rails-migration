# Provenance and Authorship

## What this package is

HarborWren Ferry Desk is an original, synthetic Rails monolith created for a software-engineering evaluation task about refactoring and data migration. "HarborWren", "Pier Nine", "Lantern Cay", "Saltmarsh Quay", "Ember Island", "Copper Dock", "North Beacon", "Willow Pier" and "Glass Harbor" are invented places. Passenger codes `P-001` through `P-008`, display names, sailing codes, booking references, dates, amounts and operation ids are fabricated fixtures in `starter/lib/harborwren/seeder.rb`. They do not describe real people, companies, vessels, routes, bookings, payments or production systems.

No real project was forked, scraped or anonymised. No customer data, real contact details, credentials, platform keys, private repositories or paid assets are used. The Rails application skeleton was generated with the public `rails new` generator and then reduced and extended; all domain code, migrations, views, tests, task text and synthetic fixtures are original to this package. The starter seed is deterministic: eight valid legacy bookings (v0/v1, held/confirmed/cancelled) and eight intentionally invalid rows are created by `HarborWren::Seeder.reset!`.

## Source of each deliverable

| Deliverable | Origin | Authorisation |
| --- | --- | --- |
| `TASK.md`, `README.md`, `PROVENANCE.md`, `DATA-LICENSE.md` | Written for this package | Original text, CC BY 4.0 (task) / MIT (code docs) |
| `starter/` legacy app, migrations, seeds, views, baseline tests | Original synthetic code; Rails skeleton from public generator | MIT; synthetic data CC BY 4.0 |
| `reference/solution.patch` and `reference/alternate.patch` | Original reference and alternative implementations written for this package | MIT |
| `verifier/` core and Playwright checks | Original black-box verification code written for this package | MIT |
| `docs/evidence/` logs, JSON and screenshots | Produced by actually running the package with Docker, RubyGems, PostgreSQL 16 and Playwright | Original evidence; synthetic data CC BY 4.0 |
| `docs/licenses/CC-BY-4.0.txt` | Creative Commons official legal code, downloaded 2026-12-28 from `creativecommons.org` | CC BY 4.0 text, reproduced with attribution |
| `docs/licenses/Apache-2.0.txt` | Apache Software Foundation canonical licence text, downloaded 2026-12-28 from `apache.org` | Apache-2.0 licence text |
| `docs/licenses/Ruby.txt` | Ruby project `COPYING` from the public Ruby repository at tag `v3_3_10`, downloaded 2026-12-28 | Ruby licence text |
| RubyGems listed in `THIRD_PARTY_NOTICES.md` | Public RubyGems releases resolved in `starter/Gemfile.lock` | Each gem keeps its declared licence; full inventory in `THIRD_PARTY_NOTICES.md` and `docs/evidence/ac5/gems.json` |
| `ruby:3.3-slim-bookworm`, `postgres:16` images | Official Docker images, pinned by digest in `starter/Dockerfile` / `docker-compose.yml` | Official image terms; public tooling |
| `playwright@1.66.1` npm package | Public npm release, used by the host UI verifier | Apache-2.0; not vendored |

## Training, evaluation and redistribution permission

The package authors dedicate the task text, synthetic fixtures and original documentation under CC BY 4.0 and the original code under MIT. This expressly permits use for AI model training, evaluation, benchmarking, adaptation, translation, modification and redistribution, including commercially, without additional restrictions, provided attribution and the applicable licence notices are retained. Third-party components remain under their own licences; see `THIRD_PARTY_NOTICES.md`.

## Reproducibility and known limits

All claimed test results in `docs/evidence/` were produced from the code in this repository and public tooling on 2026-12-28. The environment is a local/CI Docker setup, not a production deployment. The task does not simulate real payment processing, email/SMS delivery, authentication, legal compliance review, or a live ferry operator. The verification suite uses deterministic seeded data, not customer data. Independent design review was performed by separate isolated AI agent contexts and is labelled as such; it is not a human professional sign-off.

## Checksums

`docs/evidence/ac5/checksums.sha256` records SHA-256 hashes of the principal final artifacts at packaging time. It is generated after the last edit and is not used as a substitute for rerunning the tests.
