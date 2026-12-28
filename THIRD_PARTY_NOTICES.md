# Third-Party Notices

HarborWren is an original synthetic training/evaluation fixture. Its own Ruby/Rails code and documentation are MIT-licensed (see `LICENSE`), and its task text and synthetic data are CC BY 4.0 (see `DATA-LICENSE.md`).

## Runtime and build dependencies

The application depends only on gems published on **rubygems.org** (resolved in `starter/Gemfile.lock`). The build and database use the official Docker images pinned in `starter/Dockerfile` and `docker-compose.yml` (`ruby:3.3-slim-bookworm`, `postgres:16`). The Playwright UI verifier adds the public npm package `playwright@1.66.1` (Apache-2.0) on the host and runs against an existing Chromium/Edge browser; neither the npm package nor a browser is vendored here.

No third-party source code, datasets, fonts, images, audio or real personal data are copied into this repository. The synthetic names, routes, bookings and ledger values in `starter/lib/harborwren/seeder.rb` were written for this exercise.

## Gem inventory (exact installed versions)

The table below was generated from Bundler inside the pinned Ruby image. `docs/evidence/ac5/gems.json` is the machine-readable copy. Each gem is fetched from `https://rubygems.org/gems/<name>-<version>.gem`; its homepage is shown in the table. Full licence texts are shipped inside each installed gem package and RubyGems release. Standard licence texts for the licence families used here are reproduced under `docs/licenses/`.

| Gem | Version | Licence(s) declared by gemspec | Homepage |
| --- | --- | --- | --- |
| actioncable | 7.2.4 | MIT | https://rubyonrails.org |
| actionmailbox | 7.2.4 | MIT | https://rubyonrails.org |
| actionmailer | 7.2.4 | MIT | https://rubyonrails.org |
| actionpack | 7.2.4 | MIT | https://rubyonrails.org |
| actiontext | 7.2.4 | MIT | https://rubyonrails.org |
| actionview | 7.2.4 | MIT | https://rubyonrails.org |
| activejob | 7.2.4 | MIT | https://rubyonrails.org |
| activemodel | 7.2.4 | MIT | https://rubyonrails.org |
| activerecord | 7.2.4 | MIT | https://rubyonrails.org |
| activestorage | 7.2.4 | MIT | https://rubyonrails.org |
| activesupport | 7.2.4 | MIT | https://rubyonrails.org |
| base64 | 0.3.0 | Ruby, BSD-2-Clause | https://github.com/ruby/base64 |
| benchmark | 0.5.0 | Ruby, BSD-2-Clause | https://github.com/ruby/benchmark |
| bigdecimal | 4.1.4 | Ruby, BSD-2-Clause | https://github.com/ruby/bigdecimal |
| builder | 3.3.0 | MIT | https://github.com/rails/builder |
| bundler | 2.5.22 | MIT | https://bundler.io |
| cgi | 0.5.2 | Ruby, BSD-2-Clause | https://github.com/ruby/cgi |
| concurrent-ruby | 1.3.8 | MIT | http://www.concurrent-ruby.com |
| connection_pool | 2.5.5 | MIT | https://github.com/mperham/connection_pool |
| crass | 1.0.10 | MIT | https://github.com/rgrove/crass/ |
| date | 3.7.1 | Ruby, BSD-2-Clause | https://github.com/ruby/date |
| drb | 2.3.2 | Ruby, BSD-2-Clause | https://github.com/ruby/drb |
| erb | 6.1.0 | Ruby, BSD-2-Clause | https://github.com/ruby/erb |
| erubi | 1.13.1 | MIT | https://github.com/jeremyevans/erubi |
| globalid | 1.5.0 | MIT | http://www.rubyonrails.org |
| i18n | 1.15.2 | MIT | https://github.com/ruby-i18n/i18n |
| io-console | 0.9.6 | Ruby, BSD-2-Clause | https://github.com/ruby/io-console |
| irb | 1.19.0 | Ruby, BSD-2-Clause | https://github.com/ruby/irb |
| logger | 1.7.0 | Ruby, BSD-2-Clause | https://github.com/ruby/logger |
| loofah | 2.25.3 | MIT | https://github.com/flavorjones/loofah |
| mail | 2.9.1 | MIT | https://github.com/mikel/mail |
| marcel | 1.2.1 | MIT, Apache-2.0 | https://github.com/rails/marcel |
| mini_mime | 1.1.5 | MIT | https://github.com/discourse/mini_mime |
| minitest | 5.27.0 | MIT | https://minite.st/ |
| net-imap | 0.7.0 | Ruby, BSD-2-Clause | https://github.com/ruby/net-imap |
| net-pop | 0.1.2 | Ruby, BSD-2-Clause | https://github.com/ruby/net-pop |
| net-protocol | 0.4.0 | Ruby, BSD-2-Clause | https://github.com/ruby/net-protocol |
| net-smtp | 0.5.2 | Ruby, BSD-2-Clause | https://github.com/ruby/net-smtp |
| nio4r | 2.8.1 | MIT, BSD-2-Clause | https://github.com/socketry/nio4r |
| nokogiri | 1.20.0 | MIT | https://nokogiri.org |
| pg | 1.7.1 | BSD-2-Clause | https://github.com/ged/ruby-pg |
| pp | 0.6.4 | Ruby, BSD-2-Clause | https://github.com/ruby/pp |
| prettyprint | 0.2.1 | Ruby, BSD-2-Clause | https://github.com/ruby/prettyprint |
| prism | 2.3.0 | MIT | https://github.com/ruby/prism |
| puma | 8.2.1 | BSD-3-Clause | https://puma.io |
| racc | 1.8.1 | Ruby, BSD-2-Clause | https://github.com/ruby/racc |
| rack | 3.2.9 | MIT | https://github.com/rack/rack |
| rack-session | 2.1.2 | MIT | https://github.com/rack/rack-session |
| rack-test | 2.3.0 | MIT | https://github.com/rack/rack-test |
| rackup | 2.3.1 | MIT | https://github.com/rack/rackup |
| rails | 7.2.4 | MIT | https://rubyonrails.org |
| rails-dom-testing | 2.3.0 | MIT | https://github.com/rails/rails-dom-testing |
| rails-html-sanitizer | 1.7.2 | MIT | https://github.com/rails/rails-html-sanitizer |
| railties | 7.2.4 | MIT | https://rubyonrails.org |
| rake | 13.4.2 | MIT | https://github.com/ruby/rake |
| rbs | 4.4.1 | BSD-2-Clause, Ruby | https://github.com/ruby/rbs |
| rdoc | 8.2.0 | Ruby, GPL-2.0-only | https://ruby.github.io/rdoc |
| reline | 0.8.0 | Ruby | https://github.com/ruby/reline |
| securerandom | 0.4.1 | Ruby, BSD-2-Clause | https://github.com/ruby/securerandom |
| thor | 1.5.0 | MIT | https://github.com/rails/thor |
| timeout | 0.6.1 | Ruby, BSD-2-Clause | https://github.com/ruby/timeout |
| tsort | 0.2.0 | Ruby, BSD-2-Clause | https://github.com/ruby/tsort |
| tzinfo | 2.0.6 | MIT | https://tzinfo.github.io |
| useragent | 0.16.11 | MIT | https://github.com/gshutler/useragent |
| websocket-driver | 0.9.2 | Apache-2.0 | https://github.com/faye/websocket-driver-ruby |
| websocket-extensions | 0.3.0 | Apache-2.0 | https://github.com/faye/websocket-extensions-ruby |
| zeitwerk | 2.8.4 | MIT | https://github.com/fxn/zeitwerk |

## Licence families and compatibility notes

- **MIT** — Rails components, many pure-Ruby support gems and test tools. Reproduced in `docs/licenses/MIT.txt`.
- **BSD-2-Clause / BSD-3-Clause** — `pg`, `puma`, Ruby standard-library default gems and others. Reproduced in `docs/licenses/BSD-2-Clause.txt` and `docs/licenses/BSD-3-Clause.txt`.
- **Ruby licence / BSD-2-Clause (dual)** — several Ruby default gems. The Ruby licence text is reproduced in `docs/licenses/Ruby.txt`; the Ruby project permits use under either the Ruby licence or BSD-2-Clause.
- **Apache-2.0** — `websocket-driver`, `websocket-extensions` (pulled in by Rails) and Playwright tooling (not bundled). Reproduced in `docs/licenses/Apache-2.0.txt`.
- **GPL-2.0-only (dual with Ruby licence)** — `rdoc` is a transitive development/documentation dependency declared as Ruby/GPL-2.0-only. It is not linked into the application at runtime and is not modified. The Ruby licence alternative is reproduced in `docs/licenses/Ruby.txt`; GPL-2.0 is available at `https://www.gnu.org/licenses/old-licenses/gpl-2.0.txt`.
- **Ruby** — `reline` and the Ruby standard library components are part of the Ruby distribution under the Ruby licence; see `docs/licenses/Ruby.txt`.

If a tool or future environment resolves different gem versions, regenerate `starter/Gemfile.lock` and run the metadata command in `README.md`; do not assume the table above covers a changed lockfile.

## Data/task licence

The task statement, seed and synthetic data are licensed CC BY 4.0 (see `DATA-LICENSE.md`), with attribution to the HarborWren synthetic task authors. You may share, adapt, remix, train/evaluate models on, and redistribute the task and data, including commercially, provided you give appropriate credit, link to the licence, and indicate if changes were made. No additional legal or technological restrictions are imposed.
