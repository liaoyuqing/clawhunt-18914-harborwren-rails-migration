# frozen_string_literal: true

ENV["RAILS_ENV"] ||= "test"
app_root = ENV["HARBORWREN_APP"] || File.expand_path("../../starter", __dir__)
require File.join(app_root, "config/environment")
require "json"
require "open3"
require "action_dispatch/testing/integration"
require "nokogiri"

module Verifier
  REQUIRED_TABLES = %w[ticket_orders ticket_legs fare_components settlement_postings migration_issues migration_runs].freeze
  GOOD_REFERENCES = %w[HW-1001 HW-1002 HW-1003 HW-1004 HW-1005 HW-1006 HW-1101 HW-1102].freeze
  BAD_REASONS = {
    "HW-BAD-01" => "invalid_json", "HW-BAD-02" => "unknown_schema_version",
    "HW-BAD-03" => "missing_legs", "HW-BAD-04" => "invalid_amount",
    "HW-BAD-05" => "unknown_sailing", "HW-BAD-06" => "unknown_passenger",
    "HW-BAD-07" => "amount_mismatch", "HW-BAD-08" => "malformed_payload"
  }.freeze

  class Collector
    attr_reader :groups, :passed, :failed

    def initialize
      @groups = []
      @passed = 0
      @failed = 0
      @current = nil
    end

    def group(name)
      @current = { name: name, passed: 0, failed: 0, checks: [] }
      @groups << @current
      yield
    rescue StandardError => e
      fail!("group exception #{e.class}: #{e.message}", e.backtrace&.first(3)&.join(" | "))
    ensure
      @current = nil
    end

    def check(description, condition, detail = nil)
      if condition
        @passed += 1
        @current[:passed] += 1
        @current[:checks] << { name: description, ok: true }
      else
        fail!(description, detail)
      end
    end

    def fail!(description, detail = nil)
      @failed += 1
      @current[:failed] += 1
      message = detail.to_s.empty? ? description : "#{description} | #{detail}"
      message = message[0, 900]
      @current[:checks] << { name: description, ok: false, detail: message }
      @current[:failures] ||= []
      @current[:failures] << message
    end
  end

  class Probe
    attr_reader :collector

    def initialize
      @collector = Collector.new
    end

    def conn
      ActiveRecord::Base.connection
    end

    def scalar(sql)
      conn.select_value(sql)
    end

    def rows(sql)
      conn.select_rows(sql)
    end

    def table?(name)
      conn.data_source_exists?(name)
    end

    def normalized_tables?
      REQUIRED_TABLES.all? { |name| table?(name) }
    end

    def missing_tables
      REQUIRED_TABLES.reject { |name| table?(name) }
    end

    def legacy_rows_snapshot
      {
        "bookings" => conn.select_all("SELECT * FROM bookings ORDER BY id").to_a,
        "ledger_entries" => conn.select_all("SELECT * FROM ledger_entries ORDER BY id").to_a
      }
    end

    def run_rails(*arguments)
      env = { "RAILS_ENV" => "test" }
      stdout, stderr, status = Open3.capture3(env, "bin/rails", *arguments, chdir: Rails.root.to_s)
      { stdout: stdout, stderr: stderr, status: status.exitstatus, success: status.success? }
    end

    def parsed_json(result)
      text = result[:stdout].to_s
      start_at = text.index("{")
      end_at = text.rindex("}")
      return nil unless start_at && end_at && end_at >= start_at
      JSON.parse(text[start_at..end_at])
    rescue JSON::ParserError
      nil
    end

    def hash_includes?(actual, expected)
      return false unless actual.is_a?(Hash)
      expected.all? do |key, value|
        actual.key?(key) && (value.is_a?(Hash) ? hash_includes?(actual[key], value) : actual[key] == value)
      end
    end

    def html_doc(body)
      Nokogiri::HTML(body.to_s)
    end

    def hook_text(doc, hook)
      node = doc.at_css("[data-test='#{hook}']")
      node ? node.text.gsub(/\s+/, " ").strip : nil
    end

    def session
      ActionDispatch::Integration::Session.new(Rails.application)
    end

    def api_get(path)
      http = session
      http.get(path, headers: { "ACCEPT" => "application/json" })
      payload = begin
        JSON.parse(http.response.body)
      rescue JSON::ParserError
        nil
      end
      { status: http.response.status, json: payload, body: http.response.body }
    end

    def api_post(path, body)
      http = session
      http.post(path, params: JSON.generate(body), headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" })
      payload = begin
        JSON.parse(http.response.body)
      rescue JSON::ParserError
        nil
      end
      { status: http.response.status, json: payload, body: http.response.body }
    end

    def html_get(path)
      http = session
      http.get(path)
      { status: http.response.status, body: http.response.body }
    end

    def html_get_with_count(path)
      sqls = []
      callback = lambda do |_name, _start, _finish, _id, payload|
        sql = payload[:sql].to_s
        sqls << sql if sql.match?(/\A\s*SELECT/i) && payload[:name] != "SCHEMA"
      end
      response = nil
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        response = html_get(path)
      end
      response.merge(select_count: sqls.size, selects: sqls)
    end

    def sql_rejected(sql)
      rejected = false
      error = nil
      begin
        conn.transaction(requires_new: true) do
          conn.execute(sql)
          raise ActiveRecord::Rollback
        end
      rescue ActiveRecord::StatementInvalid, PG::Error => e
        rejected = true
        error = e
      end
      [rejected, error]
    end

    def quote(value)
      conn.quote(value)
    end

    def money(cents)
      sign = cents.negative? ? "-" : ""
      digits = cents.abs
      "#{sign}USD #{digits / 100}.#{format("%02d", digits % 100)}"
    end

    def structural_issues(limit = 12)
      return ["normalized tables missing"] unless normalized_tables?
      issues = []
      orders = conn.select_all("SELECT id, reference, status, base_cents, discount_cents, total_cents, discount_percent FROM ticket_orders ORDER BY id").to_a
      orders.each do |order|
        id = order["id"]
        legs = conn.select_all("SELECT position, code, fare_cents FROM ticket_legs WHERE ticket_order_id = #{id.to_i} ORDER BY position").to_a
        components = conn.select_all("SELECT kind, amount_cents FROM fare_components WHERE ticket_order_id = #{id.to_i}").to_a.to_h { |row| [row["kind"], row["amount_cents"].to_i] }
        posts = conn.select_rows("SELECT kind, amount_cents FROM settlement_postings WHERE ticket_order_id = #{id.to_i} ORDER BY kind").to_a
        base = order["base_cents"].to_i
        discount = order["discount_cents"].to_i
        total = order["total_cents"].to_i
        percent = order["discount_percent"].to_i
        ok = legs.any? &&
          legs.sum { |leg| leg["fare_cents"].to_i } == base &&
          components["base"] == base &&
          components["discount"] == discount &&
          total == base - discount &&
          discount == (base * percent) / 100
        expected_posts = case order["status"]
        when "held" then []
        when "confirmed" then [["confirm", total]]
        when "cancelled" then [["cancel", -total], ["confirm", total]]
        else []
        end
        ok &&= posts.sort_by { |row| row[0].to_s } == expected_posts.sort_by { |row| row[0].to_s }
        issues << "order #{order["reference"]}: partial or inconsistent rows" unless ok
        break if issues.size >= limit
      end
      issues
    end

    def post_count(order_reference, kind = nil)
      where_kind = kind ? " AND sp.kind = #{quote(kind)}" : ""
      scalar("SELECT COUNT(*) FROM settlement_postings sp JOIN ticket_orders o ON o.id = sp.ticket_order_id WHERE o.reference = #{quote(order_reference)}#{where_kind}").to_i
    end

    def order_status(reference)
      scalar("SELECT status FROM ticket_orders WHERE reference = #{quote(reference)}")
    end

    def parallel_posts(specs)
      ready = Queue.new
      go = Queue.new
      threads = specs.map do |spec|
        Thread.new do
          result = nil
          begin
            ActiveRecord::Base.connection_pool.with_connection do
              http = ActionDispatch::Integration::Session.new(Rails.application)
              ready << true
              go.pop
              http.post(spec[:path], params: JSON.generate(spec[:body]), headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" })
              parsed = begin
                JSON.parse(http.response.body)
              rescue JSON::ParserError
                nil
              end
              result = { status: http.response.status, json: parsed }
            end
          rescue StandardError => e
            result = { status: 0, error: "#{e.class}: #{e.message}" }
          end
          result
        end
      end
      specs.size.times { ready.pop }
      specs.size.times { go << true }
      threads.map(&:value)
    end

    def create_v1_payload(overrides = {})
      {
        "schema_version" => 1,
        "passenger_code" => "P-003",
        "passenger_name" => "Juno Fenwick",
        "sailing_code" => "HW-102",
        "segments" => [{ "code" => "HW-102-01", "fare_cents" => 1000, "fare_class" => "deck" }],
        "discount" => { "kind" => "none", "percent" => 0 },
        "currency" => "USD",
        "total_cents" => 1000,
        "status" => "held"
      }.merge(overrides)
    end

    def json_request_body(reference, schema_version, payload)
      { "reference" => reference, "schema_version" => schema_version, "payload" => payload }
    end

    def run
      legacy_before = legacy_rows_snapshot
      check_schema_constraints
      check_schema_constraints_extended
      check_migration
      check_compatibility_and_api
      check_reconcile
      check_capacity_and_zero_total
      check_query_bounds_and_regression
      check_concurrency
      check_final(legacy_before)
      report
    end

    def report
      result = {
        ok: collector.failed.zero?,
        passed: collector.passed,
        failed: collector.failed,
        groups: collector.groups.map { |group| group.merge(failures: (group[:failures] || [])[0, 12]) }
      }
      puts "VERIFIER_SUMMARY groups=#{collector.groups.size} passed=#{collector.passed} failed=#{collector.failed}"
      collector.groups.each do |group|
        puts "GROUP #{group[:name]} passed=#{group[:passed]} failed=#{group[:failed]}"
        (group[:failures] || []).first(8).each { |failure| puts "  FAIL: #{failure}" }
      end
      puts "VERIFIER_RESULT_JSON: #{JSON.generate(result)}"
      exit(result[:ok] ? 0 : 1)
    end

    def check_schema_constraints
      collector.group("schema_constraints") do
        unless normalized_tables?
          collector.check("required normalized tables exist", false, "missing=#{missing_tables.join(",")}")
          next
        end
        passenger_id = scalar("SELECT id FROM passengers ORDER BY id LIMIT 1").to_i
        sailing_id = scalar("SELECT id FROM sailings ORDER BY id LIMIT 1").to_i
        legacy_id = scalar("SELECT id FROM bookings ORDER BY id LIMIT 1").to_i
        ref = "PROBE-SCHEMA-1"
        begin
          conn.transaction(requires_new: true) do
            base_columns = "(reference, schema_version, status, passenger_id, sailing_id, base_cents, discount_cents, total_cents, discount_code, discount_percent, currency, created_at, updated_at)"
            valid_values = "(#{quote(ref)}, 1, 'confirmed', #{passenger_id}, #{sailing_id}, 1000, 100, 900, 'none', 10, 'USD', now(), now())"
            conn.execute("INSERT INTO ticket_orders #{base_columns} VALUES #{valid_values}")
            order_id = scalar("SELECT id FROM ticket_orders WHERE reference = #{quote(ref)}").to_i
            probes = {
              "rejects unknown schema_version in ticket_orders" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote("PROBE-SCHEMA-2")}, 2, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())",
              "rejects negative money in ticket_orders" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote("PROBE-SCHEMA-3")}, 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, -100, 'none', 0, 'USD', now(), now())",
              "rejects total drift in ticket_orders" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote("PROBE-SCHEMA-4")}, 1, 'held', #{passenger_id}, #{sailing_id}, 100, 10, 100, 'none', 10, 'USD', now(), now())",
              "rejects invalid status in ticket_orders" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote("PROBE-SCHEMA-5")}, 1, 'pending', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())",
              "rejects duplicate order reference" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote(ref)}, 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())",
              "rejects dangling passenger foreign key" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote("PROBE-SCHEMA-6")}, 1, 'held', 999999, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())",
              "rejects dangling sailing foreign key" => "INSERT INTO ticket_orders #{base_columns} VALUES (#{quote("PROBE-SCHEMA-7")}, 1, 'held', #{passenger_id}, 999999, 100, 0, 100, 'none', 0, 'USD', now(), now())",
              "rejects negative leg fare" => "INSERT INTO ticket_legs (ticket_order_id, position, code, fare_class, fare_cents, created_at, updated_at) VALUES (#{order_id}, 1, 'PROBE-LEG-1', 'deck', -1, now(), now())",
              "rejects dangling leg order foreign key" => "INSERT INTO ticket_legs (ticket_order_id, position, code, fare_class, fare_cents, created_at, updated_at) VALUES (999999, 1, 'PROBE-LEG-2', 'deck', 1, now(), now())",
              "rejects non-positive confirm posting" => "INSERT INTO settlement_postings (ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at) VALUES (#{order_id}, 'probe-op-neg', 'confirm', -1, 'USD', now(), now())",
              "rejects positive cancel posting" => "INSERT INTO settlement_postings (ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at) VALUES (#{order_id}, 'probe-op-pos', 'cancel', 1, 'USD', now(), now())",
              "rejects dangling posting order foreign key" => "INSERT INTO settlement_postings (ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at) VALUES (999999, 'probe-op-fk', 'confirm', 1, 'USD', now(), now())"
            }
            conn.execute("INSERT INTO settlement_postings (ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at) VALUES (#{order_id}, 'probe-op-1', 'confirm', 900, 'USD', now(), now())")
            probes["rejects duplicate (order, operation, kind) posting"] = "INSERT INTO settlement_postings (ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at) VALUES (#{order_id}, 'probe-op-1', 'confirm', 900, 'USD', now(), now())"
            probes["rejects a second confirm posting for one order"] = "INSERT INTO settlement_postings (ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at) VALUES (#{order_id}, 'probe-op-2', 'confirm', 900, 'USD', now(), now())"
            probes.each do |description, sql|
              rejected, error = sql_rejected(sql)
              collector.check(description, rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            end
            raise ActiveRecord::Rollback
          end
        rescue StandardError => e
          collector.check("schema probe transaction completed", false, "#{e.class}: #{e.message}")
        end
        begin
          conn.transaction(requires_new: true) do
            issue_columns = "(legacy_booking_id, source_reference, schema_version, reason_code, detail, created_at, updated_at)"
            conn.execute("INSERT INTO migration_issues #{issue_columns} VALUES (#{legacy_id}, 'HW-PROBE-ISSUE', 0, 'invalid_json', 'probe', now(), now())")
            rejected, error = sql_rejected("INSERT INTO migration_issues #{issue_columns} VALUES (#{legacy_id}, 'HW-PROBE-ISSUE', 0, 'invalid_json', 'probe', now(), now())")
            collector.check("rejects duplicate issue for one legacy booking", rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            raise ActiveRecord::Rollback
          end
        rescue StandardError => e
          collector.check("issue probe transaction completed", false, "#{e.class}: #{e.message}")
        end
      end
    end

    def check_schema_constraints_extended
      collector.group("schema_constraints_extended") do
        unless normalized_tables?
          collector.check("required normalized tables exist for extended probes", false, "missing=#{missing_tables.join(",")}")
          next
        end
        passenger_id = scalar("SELECT id FROM passengers ORDER BY id LIMIT 1").to_i
        sailing_id = scalar("SELECT id FROM sailings ORDER BY id LIMIT 1").to_i
        legacy_id = scalar("SELECT id FROM bookings ORDER BY id LIMIT 1").to_i
        begin
          conn.transaction(requires_new: true) do
            order_columns = "(reference, schema_version, status, passenger_id, sailing_id, base_cents, discount_cents, total_cents, discount_code, discount_percent, currency, created_at, updated_at)"
            conn.execute("INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-1', 1, 'confirmed', #{passenger_id}, #{sailing_id}, 1000, 100, 900, 'none', 10, 'USD', now(), now())")
            order_id = scalar("SELECT id FROM ticket_orders WHERE reference = 'PROBE-EXT-1'").to_i
            probes = {
              "rejects discount_percent above 100" => "INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-PCT', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 10, 90, 'none', 101, 'USD', now(), now())",
              "rejects discount_percent below zero" => "INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-PCT2', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', -1, 'USD', now(), now())",
              "rejects empty discount_code" => "INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-CODE', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, '', 0, 'USD', now(), now())",
              "rejects non-USD order currency" => "INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-CUR', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'EUR', now(), now())"
            }
            leg_columns = "(ticket_order_id, position, code, fare_class, fare_cents, created_at, updated_at)"
            conn.execute("INSERT INTO ticket_legs #{leg_columns} VALUES (#{order_id}, 1, 'PROBE-EXT-LEG', 'deck', 1000, now(), now())")
            probes["rejects duplicate leg position within one order"] = "INSERT INTO ticket_legs #{leg_columns} VALUES (#{order_id}, 1, 'PROBE-EXT-POS', 'deck', 100, now(), now())"
            probes["rejects duplicate leg code within one order"] = "INSERT INTO ticket_legs #{leg_columns} VALUES (#{order_id}, 2, 'PROBE-EXT-LEG', 'deck', 100, now(), now())"
            probes["rejects zero leg position"] = "INSERT INTO ticket_legs #{leg_columns} VALUES (#{order_id}, 0, 'PROBE-EXT-ZERO', 'deck', 100, now(), now())"
            probes["rejects blank leg code"] = "INSERT INTO ticket_legs #{leg_columns} VALUES (#{order_id}, 2, '', 'deck', 100, now(), now())"
            comp_columns = "(ticket_order_id, kind, amount_cents, created_at, updated_at)"
            conn.execute("INSERT INTO fare_components #{comp_columns} VALUES (#{order_id}, 'base', 1000, now(), now())")
            conn.execute("INSERT INTO fare_components #{comp_columns} VALUES (#{order_id}, 'discount', 100, now(), now())")
            probes["rejects duplicate fare component kind"] = "INSERT INTO fare_components #{comp_columns} VALUES (#{order_id}, 'base', 1000, now(), now())"
            probes["rejects negative fare component"] = "INSERT INTO fare_components #{comp_columns} VALUES (#{order_id}, 'discount', -1, now(), now())"
            probes["rejects dangling fare component order foreign key"] = "INSERT INTO fare_components #{comp_columns} VALUES (999999, 'base', 100, now(), now())"
            post_columns = "(ticket_order_id, operation_id, kind, amount_cents, currency, created_at, updated_at)"
            conn.execute("INSERT INTO settlement_postings #{post_columns} VALUES (#{order_id}, 'ext-confirm', 'confirm', 900, 'USD', now(), now())")
            conn.execute("INSERT INTO settlement_postings #{post_columns} VALUES (#{order_id}, 'ext-cancel', 'cancel', -900, 'USD', now(), now())")
            probes["rejects duplicate cancel posting for one order"] = "INSERT INTO settlement_postings #{post_columns} VALUES (#{order_id}, 'ext-cancel-2', 'cancel', -900, 'USD', now(), now())"
            probes["rejects unknown posting kind"] = "INSERT INTO settlement_postings #{post_columns} VALUES (#{order_id}, 'ext-kind', 'refund', -900, 'USD', now(), now())"
            probes["rejects blank posting operation_id"] = "INSERT INTO settlement_postings #{post_columns} VALUES (#{order_id}, '', 'confirm', 900, 'USD', now(), now())"
            probes["rejects non-USD posting currency"] = "INSERT INTO settlement_postings #{post_columns} VALUES (#{order_id}, 'ext-cur', 'confirm', 900, 'EUR', now(), now())"
            probes["rejects update that drifts order total"] = "UPDATE ticket_orders SET total_cents = total_cents + 1 WHERE id = #{order_id}"
            probes["rejects update to invalid order status"] = "UPDATE ticket_orders SET status = 'pending' WHERE id = #{order_id}"
            probes.each do |description, sql|
              rejected, error = sql_rejected(sql)
              collector.check(description, rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            end
            conn.execute("INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-L1', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())")
            conn.execute("INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-L2', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())")
            conn.execute("UPDATE ticket_orders SET legacy_booking_id = #{legacy_id} WHERE reference = 'PROBE-EXT-L1'")
            rejected, error = sql_rejected("UPDATE ticket_orders SET legacy_booking_id = #{legacy_id} WHERE reference = 'PROBE-EXT-L2'")
            collector.check("rejects duplicate legacy_booking_id on one migrated order", rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            conn.execute("INSERT INTO ticket_orders #{order_columns} VALUES ('PROBE-EXT-FK', 1, 'held', #{passenger_id}, #{sailing_id}, 100, 0, 100, 'none', 0, 'USD', now(), now())")
            rejected, error = sql_rejected("UPDATE ticket_orders SET legacy_booking_id = 999999 WHERE reference = 'PROBE-EXT-FK'")
            collector.check("rejects dangling legacy_booking_id foreign key", rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            raise ActiveRecord::Rollback
          end
        rescue StandardError => e
          collector.check("extended schema probe transaction completed", false, "#{e.class}: #{e.message}")
        end
        begin
          conn.transaction(requires_new: true) do
            run_columns = "(name, cursor, migrated_count, issue_count, status, created_at, updated_at)"
            conn.execute("INSERT INTO migration_runs #{run_columns} VALUES ('PROBE-RUN', 0, 0, 0, 'in_progress', now(), now())")
            run_probes = {
              "rejects duplicate migration run name" => "INSERT INTO migration_runs #{run_columns} VALUES ('PROBE-RUN', 0, 0, 0, 'in_progress', now(), now())",
              "rejects negative migration cursor" => "INSERT INTO migration_runs #{run_columns} VALUES ('PROBE-RUN-CURSOR', -1, 0, 0, 'in_progress', now(), now())",
              "rejects negative migration migrated_count" => "INSERT INTO migration_runs #{run_columns} VALUES ('PROBE-RUN-COUNT', 0, -1, 0, 'in_progress', now(), now())",
              "rejects invalid migration run status" => "INSERT INTO migration_runs #{run_columns} VALUES ('PROBE-RUN-STATUS', 0, 0, 0, 'paused', now(), now())"
            }
            run_probes.each do |description, sql|
              rejected, error = sql_rejected(sql)
              collector.check(description, rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            end
            raise ActiveRecord::Rollback
          end
        rescue StandardError => e
          collector.check("migration run probe transaction completed", false, "#{e.class}: #{e.message}")
        end
        begin
          conn.transaction(requires_new: true) do
            issue_columns = "(legacy_booking_id, source_reference, schema_version, reason_code, detail, created_at, updated_at)"
            conn.execute("INSERT INTO migration_issues #{issue_columns} VALUES (#{legacy_id}, 'HW-PROBE-EXT', 0, 'invalid_json', 'probe', now(), now())")
            issue_probes = {
              "rejects unknown migration issue reason" => "INSERT INTO migration_issues #{issue_columns} VALUES (#{legacy_id}, 'HW-PROBE-EXT', 0, 'mystery', 'probe', now(), now())",
              "rejects empty migration issue detail" => "INSERT INTO migration_issues #{issue_columns} VALUES (#{legacy_id}, 'HW-PROBE-EXT', 0, 'invalid_json', '', now(), now())"
            }
            issue_probes["rejects unknown migration issue reason"] = "UPDATE migration_issues SET reason_code = 'mystery' WHERE legacy_booking_id = #{legacy_id}"
            issue_probes["rejects empty migration issue detail"] = "UPDATE migration_issues SET detail = '' WHERE legacy_booking_id = #{legacy_id}"
            issue_probes["rejects dangling legacy_booking_id on issue"] = "UPDATE migration_issues SET legacy_booking_id = 999999 WHERE legacy_booking_id = #{legacy_id}"
            issue_probes.each do |description, sql|
              rejected, error = sql_rejected(sql)
              collector.check(description, rejected, error ? "#{error.class}: #{error.message}" : "statement was accepted")
            end
            raise ActiveRecord::Rollback
          end
        rescue StandardError => e
          collector.check("migration issue probe transaction completed", false, "#{e.class}: #{e.message}")
        end
      end
    end

    def check_migration
      collector.group("legacy_migration_and_resume") do
        unless normalized_tables?
          collector.check("migration task available on normalized schema", false, "missing=#{missing_tables.join(",")}")
          next
        end
        first_id = scalar("SELECT id FROM bookings ORDER BY id LIMIT 1").to_i
        second_source_id = scalar("SELECT id FROM bookings ORDER BY id LIMIT 1 OFFSET 1").to_i
        blocked_source_id = scalar("SELECT id FROM bookings ORDER BY id LIMIT 1 OFFSET 2").to_i
        fresh_reconcile = run_rails("ticketing:reconcile")
        fresh_report = parsed_json(fresh_reconcile)
        collector.check("reconcile before migration exits 1 with all 16 legacy rows unaccounted", fresh_reconcile[:status] == 1 && fresh_report.is_a?(Hash) && fresh_report["ok"] == false && fresh_report.dig("legacy", "total") == 16 && fresh_report.dig("legacy", "unaccounted") == 16 && fresh_report.dig("checks", "legacy_accounted") == false, "exit=#{fresh_reconcile[:status]} report=#{fresh_report.inspect[0, 500]}")
        child_pid = nil
        child_alive = false
        child_log = "/tmp/harborwren-migrate-interrupt.log"
        begin
          conn.transaction(requires_new: true) do
            conn.execute("SELECT id FROM bookings WHERE id = #{blocked_source_id} FOR UPDATE")
            child_pid = Process.spawn({ "RAILS_ENV" => "test" }, "bin/rails", "ticketing:migrate_legacy[2]", out: child_log, err: child_log, chdir: Rails.root.to_s)
            deadline = Time.now + 30
            loop do
              cursor_now = scalar("SELECT cursor FROM migration_runs WHERE name = 'legacy_bookings'").to_i
              migrated_now = scalar("SELECT COUNT(*) FROM ticket_orders WHERE legacy_booking_id IS NOT NULL").to_i
              break if cursor_now == second_source_id && migrated_now == 2
              break if Time.now > deadline
              sleep 0.15
            end
            reaped = Process.waitpid(child_pid, Process::WNOHANG)
            child_alive = reaped.nil?
            if reaped
              child_pid = nil
            end
            cursor_now = scalar("SELECT cursor FROM migration_runs WHERE name = 'legacy_bookings'").to_i
            migrated_now = scalar("SELECT COUNT(*) FROM ticket_orders WHERE legacy_booking_id IS NOT NULL").to_i
            collector.check("batch size 2 commits first checkpoint while next batch is blocked", cursor_now == second_source_id && migrated_now == 2 && child_alive, "cursor=#{cursor_now} expected=#{second_source_id} migrated=#{migrated_now} child_alive=#{child_alive} log=#{File.exist?(child_log) ? File.read(child_log)[-400..] : "absent"}")
            if child_alive && child_pid
              Process.kill("KILL", child_pid) rescue nil
              Process.wait(child_pid) rescue nil
              child_pid = nil
            end
            structure = structural_issues
            collector.check("killed migration leaves no partial order in committed batches", structure.empty?, structure.join(" ; "))
            raise ActiveRecord::Rollback
          end
        ensure
          if child_pid
            Process.kill("KILL", child_pid) rescue nil
            Process.wait(child_pid) rescue nil
          end
        end
        cursor = scalar("SELECT cursor FROM migration_runs WHERE name = 'legacy_bookings'").to_i
        accounted = scalar("SELECT (SELECT COUNT(*) FROM ticket_orders WHERE legacy_booking_id IS NOT NULL) + (SELECT COUNT(*) FROM migration_issues)").to_i
        collector.check("after kill the committed checkpoint accounts exactly two rows", cursor == second_source_id && accounted == 2, "cursor=#{cursor} expected=#{second_source_id} accounted=#{accounted}")
        partial = run_rails("ticketing:reconcile")
        partial_report = parsed_json(partial)
        collector.check("reconcile after the first checkpoint exits 1 with 14 unaccounted legacy rows", partial[:status] == 1 && partial_report.is_a?(Hash) && partial_report["ok"] == false && partial_report.dig("legacy", "migrated") == 2 && partial_report.dig("legacy", "issued") == 0 && partial_report.dig("legacy", "unaccounted") == 14 && partial_report.dig("checks", "legacy_accounted") == false, "exit=#{partial[:status]} report=#{partial_report.inspect[0, 500]}")

        full = run_rails("ticketing:migrate_legacy[200]")
        collector.check("migration task prints a JSON summary object", full[:success] && parsed_json(full).is_a?(Hash), "stdout=#{full[:stdout].to_s[-400..]}")
        collector.check("full migration exits 0", full[:success], full[:stderr].to_s[-500..] || full[:stdout].to_s[-500..])
        migrated_refs = rows("SELECT reference FROM ticket_orders WHERE legacy_booking_id IS NOT NULL ORDER BY reference").flatten.map(&:to_s)
        collector.check("exactly the eight valid legacy rows migrate", migrated_refs == GOOD_REFERENCES.sort, "got=#{migrated_refs.inspect}")
        issue_rows = conn.select_all("SELECT source_reference, reason_code FROM migration_issues ORDER BY source_reference").to_a
        issue_map = issue_rows.to_h { |row| [row["source_reference"], row["reason_code"]] }
        collector.check("isolated bad rows carry exact reason codes", issue_map == BAD_REASONS, "got=#{issue_map.inspect}")
        legacy_total = scalar("SELECT COUNT(*) FROM bookings").to_i
        migrated_total = scalar("SELECT COUNT(*) FROM ticket_orders WHERE legacy_booking_id IS NOT NULL").to_i
        issue_total = scalar("SELECT COUNT(*) FROM migration_issues").to_i
        collector.check("all legacy source rows are accounted", legacy_total == 16 && migrated_total == 8 && issue_total == 8, "legacy=#{legacy_total} migrated=#{migrated_total} issues=#{issue_total}")
        statuses = rows("SELECT status, COUNT(*) FROM ticket_orders WHERE legacy_booking_id IS NOT NULL GROUP BY status ORDER BY status").to_h { |status, count| [status, count.to_i] }
        collector.check("migrated status counts are held 3, confirmed 3, cancelled 2", statuses == { "cancelled" => 2, "confirmed" => 3, "held" => 3 }, "got=#{statuses.inspect}")
        structure = structural_issues
        collector.check("migrated orders have complete legs, components and postings", structure.empty?, structure.join(" ; "))
        run_after = conn.select_all("SELECT cursor, migrated_count, issue_count, status FROM migration_runs WHERE name = 'legacy_bookings'").to_a.first
        expected_run = { "cursor" => 16, "migrated_count" => 8, "issue_count" => 8, "status" => "completed" }
        collector.check("migration run records final cursor 16, counts 8/8 and completed status", hash_includes?(run_after, expected_run), "run=#{run_after.inspect}")
        counts_before = [scalar("SELECT COUNT(*) FROM ticket_orders").to_i, scalar("SELECT COUNT(*) FROM migration_issues").to_i, scalar("SELECT COUNT(*) FROM settlement_postings").to_i]
        rerun = run_rails("ticketing:migrate_legacy[200]")
        counts_after = [scalar("SELECT COUNT(*) FROM ticket_orders").to_i, scalar("SELECT COUNT(*) FROM migration_issues").to_i, scalar("SELECT COUNT(*) FROM settlement_postings").to_i]
        collector.check("re-running migration exits 0", rerun[:success], rerun[:stderr].to_s[-500..])
        collector.check("re-running migration adds no orders, issues or postings", counts_before == counts_after, "before=#{counts_before.inspect} after=#{counts_after.inspect}")
        run_again = conn.select_all("SELECT cursor, migrated_count, issue_count, status FROM migration_runs WHERE name = 'legacy_bookings'").to_a.first
        collector.check("re-running migration leaves cursor, counts and completed status unchanged", run_again == run_after, "before=#{run_after.inspect} after=#{run_again.inspect}")
        zero_batch = run_rails("ticketing:migrate_legacy[0]")
        collector.check("invalid batch size exits non-zero", zero_batch[:status] != 0, "exit=#{zero_batch[:status]} stdout=#{zero_batch[:stdout].to_s[-300..]}")

        baseline_cursor = scalar("SELECT MAX(id) FROM bookings WHERE reference NOT LIKE 'HW-PROBE-%'").to_i
        baseline_counts = [scalar("SELECT COUNT(*) FROM ticket_orders").to_i, scalar("SELECT COUNT(*) FROM migration_issues").to_i]
        probe_refs = ["HW-PROBE-RAW", "HW-PROBE-MISMATCH", "HW-PROBE-CONSTRAINT"]
        valid_legacy_payload = JSON.generate({
          "schema_version" => 1, "passenger_code" => "P-001", "passenger_name" => "Avery Quill", "sailing_code" => "HW-102",
          "segments" => [{ "code" => "HW-PROBE-RAW-LEG", "fare_cents" => 1000, "fare_class" => "deck" }],
          "discount" => { "kind" => "none", "percent" => 0 }, "currency" => "USD", "total_cents" => 1000, "status" => "held"
        })
        duplicate_leg_payload = JSON.generate({
          "schema_version" => 1, "passenger_code" => "P-001", "passenger_name" => "Avery Quill", "sailing_code" => "HW-102",
          "segments" => [{ "code" => "HW-DUP-LEG", "fare_cents" => 500, "fare_class" => "deck" }, { "code" => "HW-DUP-LEG", "fare_cents" => 500, "fare_class" => "cabin" }],
          "discount" => { "kind" => "none", "percent" => 0 }, "currency" => "USD", "total_cents" => 1000, "status" => "held"
        })
        probe_ids = []
        begin
          raw_id = scalar("INSERT INTO bookings (reference, schema_version, status, payload, raw_payload, created_at, updated_at) VALUES ('HW-PROBE-RAW', 1, 'held', #{quote(valid_legacy_payload)}::jsonb, '{\"schema_version\":1,\"segments\":', now(), now()) RETURNING id").to_i
          raw_id = first_id if raw_id.zero?
          probe_ids << raw_id unless raw_id.zero? || raw_id == first_id
          mismatch_id = scalar("INSERT INTO bookings (reference, schema_version, status, payload, raw_payload, created_at, updated_at) VALUES ('HW-PROBE-MISMATCH', 1, 'held', '{\"schema_version\":0}'::jsonb, NULL, now(), now()) RETURNING id").to_i
          probe_ids << mismatch_id unless mismatch_id.zero?
          constraint_id = scalar("INSERT INTO bookings (reference, schema_version, status, payload, raw_payload, created_at, updated_at) VALUES ('HW-PROBE-CONSTRAINT', 1, 'held', #{quote(duplicate_leg_payload)}::jsonb, NULL, now(), now()) RETURNING id").to_i
          probe_ids << constraint_id unless constraint_id.zero?
          probe_result = run_rails("ticketing:migrate_legacy[200]")
          probe_reasons = conn.select_all("SELECT source_reference, reason_code FROM migration_issues WHERE source_reference IN ('HW-PROBE-RAW', 'HW-PROBE-MISMATCH', 'HW-PROBE-CONSTRAINT') ORDER BY source_reference").to_a.to_h { |row| [row["source_reference"], row["reason_code"]] }
          collector.check("migration handles raw-only probe rows and returns a JSON summary", probe_result[:success] && parsed_json(probe_result).is_a?(Hash), "exit=#{probe_result[:status]} stdout=#{probe_result[:stdout].to_s[-400..]} stderr=#{probe_result[:stderr].to_s[-300..]}")
          collector.check("raw_payload wins over valid payload (invalid_json isolated)", probe_reasons["HW-PROBE-RAW"] == "invalid_json" && scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference = 'HW-PROBE-RAW'").to_i.zero?, "reasons=#{probe_reasons.inspect}")
          collector.check("column/payload schema_version mismatch is isolated as schema_version_mismatch", probe_reasons["HW-PROBE-MISMATCH"] == "schema_version_mismatch" && scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference = 'HW-PROBE-MISMATCH'").to_i.zero?, "reasons=#{probe_reasons.inspect}")
          constraint_partial = scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference = 'HW-PROBE-CONSTRAINT'").to_i
          constraint_issues = scalar("SELECT COUNT(*) FROM migration_issues WHERE source_reference = 'HW-PROBE-CONSTRAINT' AND reason_code = 'constraint_violation'").to_i
          collector.check("database constraint failure isolates the whole row as constraint_violation", probe_result[:success] && probe_reasons["HW-PROBE-CONSTRAINT"] == "constraint_violation" && constraint_partial.zero? && constraint_issues == 1, "reasons=#{probe_reasons.inspect} partial_orders=#{constraint_partial}")
        ensure
          probe_refs.each do |probe_ref|
            probe_order_ids = conn.select_values("SELECT id FROM ticket_orders WHERE reference = #{quote(probe_ref)}")
            unless probe_order_ids.empty?
              ids = probe_order_ids.map(&:to_i).join(",")
              conn.execute("DELETE FROM settlement_postings WHERE ticket_order_id IN (#{ids})")
              conn.execute("DELETE FROM fare_components WHERE ticket_order_id IN (#{ids})")
              conn.execute("DELETE FROM ticket_legs WHERE ticket_order_id IN (#{ids})")
              conn.execute("DELETE FROM ticket_orders WHERE id IN (#{ids})")
            end
            conn.execute("DELETE FROM migration_issues WHERE source_reference = #{quote(probe_ref)}")
            conn.execute("DELETE FROM bookings WHERE reference = #{quote(probe_ref)}")
          end
          conn.execute("UPDATE migration_runs SET cursor = #{baseline_cursor}, migrated_count = #{baseline_counts[0]}, issue_count = #{baseline_counts[1]}, status = 'completed' WHERE name = 'legacy_bookings'")
        end
        collector.check("probe cleanup restores counts and completed migration state", [scalar("SELECT COUNT(*) FROM ticket_orders").to_i, scalar("SELECT COUNT(*) FROM migration_issues").to_i] == baseline_counts && scalar("SELECT cursor FROM migration_runs WHERE name = 'legacy_bookings'").to_i == baseline_cursor && scalar("SELECT COUNT(*) FROM bookings WHERE reference LIKE 'HW-PROBE-%'").to_i.zero?, "counts=#{[scalar("SELECT COUNT(*) FROM ticket_orders").to_i, scalar("SELECT COUNT(*) FROM migration_issues").to_i].inspect} cursor=#{scalar("SELECT cursor FROM migration_runs WHERE name = 'legacy_bookings'")}")
      end
    end

    def pure_golden_v0_held
      {
        "schema_version" => 0,
        "passenger" => { "code" => "P-001", "name" => "Avery Quill" },
        "sailing" => { "code" => "HW-101", "route" => "Pier Nine to Lantern Cay" },
        "ticket" => { "legs" => [
          { "segment" => "HW-101-01", "fare" => "12.50", "class" => "deck" },
          { "segment" => "HW-101-02", "fare" => "7.25", "class" => "cabin" }
        ] },
        "discount" => { "type" => "islander", "percent" => 15 },
        "total" => "16.79",
        "status" => "held"
      }
    end

    def pure_golden_v1_confirmed
      {
        "schema_version" => 1,
        "passenger_code" => "P-002",
        "passenger_name" => "Mira Vale",
        "sailing_code" => "HW-101",
        "segments" => [
          { "code" => "HW-101-01", "fare_cents" => 1800, "fare_class" => "deck" },
          { "code" => "HW-101-02", "fare_cents" => 950, "fare_class" => "cabin" }
        ],
        "discount" => { "kind" => "student", "percent" => 10 },
        "currency" => "USD",
        "total_cents" => 2475,
        "status" => "confirmed"
      }
    end

    def pure_golden_v0_cancelled
      {
        "schema_version" => 0,
        "passenger" => { "code" => "P-003", "name" => "Juno Fenwick" },
        "sailing" => { "code" => "HW-101", "route" => "Pier Nine to Lantern Cay" },
        "ticket" => { "legs" => [
          { "segment" => "HW-101-01", "fare" => "15.00", "class" => "deck" },
          { "segment" => "HW-101-02", "fare" => "5.50", "class" => "cabin" }
        ] },
        "discount" => { "type" => "islander", "percent" => 25 },
        "total" => "15.38",
        "status" => "cancelled"
      }
    end

    def check_compatibility_and_api
      collector.group("compatibility_and_api") do
        show = api_get("/api/v1/bookings/HW-1001")
        collector.check("legacy v0 detail returns 200", show[:status] == 200, "status=#{show[:status]}")
        collector.check("legacy v0 detail exact golden payload and string amounts", show[:json] == { "reference" => "HW-1001", "schema_version" => 0, "status" => "held", "payload" => pure_golden_v0_held }, "got=#{show[:json].inspect}")
        show_v1 = api_get("/api/v1/bookings/HW-1002")
        collector.check("legacy v1 detail exact golden payload and integer cents", show_v1[:json] == { "reference" => "HW-1002", "schema_version" => 1, "status" => "confirmed", "payload" => pure_golden_v1_confirmed }, "got=#{show_v1[:json].inspect}")
        show_cancelled = api_get("/api/v1/bookings/HW-1003")
        collector.check("legacy cancelled v0 keeps original schema and string total", show_cancelled[:json] == { "reference" => "HW-1003", "schema_version" => 0, "status" => "cancelled", "payload" => pure_golden_v0_cancelled }, "got=#{show_cancelled[:json].inspect}")

        confirm = api_post("/api/v1/bookings/HW-1001/confirm", { "operation_id" => "verify-confirm-1" })
        expected_confirm = {
          "reference" => "HW-1001", "action" => "confirm", "status" => "confirmed", "operation_id" => "verify-confirm-1",
          "pricing" => { "base_cents" => 1975, "discount_cents" => 296, "total_cents" => 1679, "refundable_cents" => 1679 },
          "refunded_cents" => 0,
          "posting" => { "kind" => "confirm", "operation_id" => "verify-confirm-1", "amount_cents" => 1679 },
          "replayed" => false
        }
        collector.check("confirm held v0 returns exact contract", confirm[:status] == 200 && confirm[:json] == expected_confirm, "status=#{confirm[:status]} body=#{confirm[:json].inspect}")
        collector.check("confirm writes one positive posting and confirmed status", normalized_tables? && order_status("HW-1001") == "confirmed" && post_count("HW-1001") == 1 && post_count("HW-1001", "confirm") == 1 && scalar("SELECT amount_cents FROM settlement_postings sp JOIN ticket_orders o ON o.id = sp.ticket_order_id WHERE o.reference = 'HW-1001' AND sp.kind = 'confirm'").to_i == 1679, "status=#{normalized_tables? ? order_status("HW-1001") : "missing tables"} postings=#{normalized_tables? ? post_count("HW-1001") : "n/a"}")
        replay = api_post("/api/v1/bookings/HW-1001/confirm", { "operation_id" => "verify-confirm-1" })
        collector.check("confirm replay returns replayed true and identical result", replay[:status] == 200 && replay[:json] == expected_confirm.merge("replayed" => true), "status=#{replay[:status]} body=#{replay[:json].inspect}")
        collector.check("confirm replay does not add a posting", normalized_tables? && post_count("HW-1001") == 1, "postings=#{normalized_tables? ? post_count("HW-1001") : "n/a"}")
        conflict = api_post("/api/v1/bookings/HW-1001/confirm", { "operation_id" => "verify-confirm-2" })
        collector.check("second confirm with different operation is 409 already_confirmed", conflict[:status] == 409 && conflict[:json].to_h.dig("error", "code") == "already_confirmed", "status=#{conflict[:status]} body=#{conflict[:json].inspect}")
        collector.check("rejected second confirm leaves posting count one", normalized_tables? && post_count("HW-1001") == 1, "postings=#{normalized_tables? ? post_count("HW-1001") : "n/a"}")
        show_confirmed = api_get("/api/v1/bookings/HW-1001")
        collector.check("old detail api reflects canonical status and keeps v0 types", show_confirmed[:json] == { "reference" => "HW-1001", "schema_version" => 0, "status" => "confirmed", "payload" => pure_golden_v0_held.merge("status" => "confirmed") }, "got=#{show_confirmed[:json].inspect}")

        cancel = api_post("/api/v1/bookings/HW-1001/cancel", { "operation_id" => "verify-cancel-1" })
        expected_cancel = {
          "reference" => "HW-1001", "action" => "cancel", "status" => "cancelled", "operation_id" => "verify-cancel-1",
          "pricing" => { "base_cents" => 1975, "discount_cents" => 296, "total_cents" => 1679, "refundable_cents" => 0 },
          "refunded_cents" => 1679,
          "posting" => { "kind" => "cancel", "operation_id" => "verify-cancel-1", "amount_cents" => -1679 },
          "replayed" => false
        }
        collector.check("cancel confirmed v0 returns exact reversal contract", cancel[:status] == 200 && cancel[:json] == expected_cancel, "status=#{cancel[:status]} body=#{cancel[:json].inspect}")
        collector.check("cancel writes one negative reversal posting", normalized_tables? && order_status("HW-1001") == "cancelled" && post_count("HW-1001") == 2 && post_count("HW-1001", "cancel") == 1 && scalar("SELECT amount_cents FROM settlement_postings sp JOIN ticket_orders o ON o.id = sp.ticket_order_id WHERE o.reference = 'HW-1001' AND sp.kind = 'cancel'").to_i == -1679, "status=#{normalized_tables? ? order_status("HW-1001") : "missing tables"} postings=#{normalized_tables? ? post_count("HW-1001") : "n/a"}")
        cancel_replay = api_post("/api/v1/bookings/HW-1001/cancel", { "operation_id" => "verify-cancel-1" })
        collector.check("cancel replay returns replayed true with no new posting", cancel_replay[:status] == 200 && cancel_replay[:json] == expected_cancel.merge("replayed" => true) && normalized_tables? && post_count("HW-1001") == 2, "status=#{cancel_replay[:status]} body=#{cancel_replay[:json].inspect}")
        cancel_other = api_post("/api/v1/bookings/HW-1001/cancel", { "operation_id" => "verify-cancel-2" })
        collector.check("second cancel with different operation is 409 already_cancelled", cancel_other[:status] == 409 && cancel_other[:json].to_h.dig("error", "code") == "already_cancelled" && normalized_tables? && post_count("HW-1001") == 2, "status=#{cancel_other[:status]} body=#{cancel_other[:json].inspect}")
        confirm_cancelled = api_post("/api/v1/bookings/HW-1001/confirm", { "operation_id" => "verify-confirm-3" })
        collector.check("confirm on cancelled order is 409 cancelled", confirm_cancelled[:status] == 409 && confirm_cancelled[:json].to_h.dig("error", "code") == "cancelled", "status=#{confirm_cancelled[:status]} body=#{confirm_cancelled[:json].inspect}")

        confirm_v1 = api_post("/api/v1/bookings/HW-1004/confirm", { "operation_id" => "verify-confirm-1004" })
        collector.check("v1 held order confirms with integer pricing", confirm_v1[:status] == 200 && confirm_v1[:json].to_h["status"] == "confirmed" && confirm_v1[:json].to_h["pricing"] == { "base_cents" => 1500, "discount_cents" => 300, "total_cents" => 1200, "refundable_cents" => 1200 } && confirm_v1[:json].to_h.dig("posting", "amount_cents") == 1200, "status=#{confirm_v1[:status]} body=#{confirm_v1[:json].inspect}")
        cancel_held = api_post("/api/v1/bookings/HW-1102/cancel", { "operation_id" => "verify-cancel-held" })
        collector.check("cancel on held order is 409 not_confirmed and posts nothing", cancel_held[:status] == 409 && cancel_held[:json].to_h.dig("error", "code") == "not_confirmed" && normalized_tables? && order_status("HW-1102") == "held" && post_count("HW-1102").zero?, "status=#{cancel_held[:status]} body=#{cancel_held[:json].inspect}")
        confirm_legacy_cancelled = api_post("/api/v1/bookings/HW-1003/confirm", { "operation_id" => "verify-confirm-cancelled" })
        collector.check("confirm on legacy cancelled order is 409 cancelled", confirm_legacy_cancelled[:status] == 409 && confirm_legacy_cancelled[:json].to_h.dig("error", "code") == "cancelled", "status=#{confirm_legacy_cancelled[:status]} body=#{confirm_legacy_cancelled[:json].inspect}")
        invalid_op = api_post("/api/v1/bookings/HW-1102/confirm", { "operation_id" => "" })
        collector.check("empty operation_id is 422 invalid_operation_id", invalid_op[:status] == 422 && invalid_op[:json].to_h.dig("error", "code") == "invalid_operation_id", "status=#{invalid_op[:status]} body=#{invalid_op[:json].inspect}")
        missing_booking = api_post("/api/v1/bookings/HW-NOPE-404/confirm", { "operation_id" => "verify-missing" })
        collector.check("unknown booking is 404 booking_not_found", missing_booking[:status] == 404 && missing_booking[:json].to_h.dig("error", "code") == "booking_not_found", "status=#{missing_booking[:status]} body=#{missing_booking[:json].inspect}")

        v0_payload = {
          "schema_version" => 0,
          "passenger" => { "code" => "P-004", "name" => "Rook Marlow" },
          "sailing" => { "code" => "HW-202", "route" => "Willow Pier to Glass Harbor" },
          "ticket" => { "legs" => [
            { "segment" => "HW-202-01", "fare" => "10.00", "class" => "deck" },
            { "segment" => "HW-202-02", "fare" => "10.50", "class" => "cabin" }
          ] },
          "discount" => { "type" => "islander", "percent" => 25 },
          "total" => "15.38",
          "status" => "held"
        }
        create_v0 = api_post("/api/v1/bookings", json_request_body("HW-VERIFY-V0", 0, v0_payload))
        expected_v0_response = {
          "reference" => "HW-VERIFY-V0", "schema_version" => 0, "status" => "held", "payload" => v0_payload,
          "pricing" => { "base_cents" => 2050, "discount_cents" => 512, "total_cents" => 1538, "refundable_cents" => 1538 }
        }
        collector.check("new v0 order returns floor-cent pricing and string payload", create_v0[:status] == 201 && create_v0[:json] == expected_v0_response, "status=#{create_v0[:status]} body=#{create_v0[:json].inspect}")
        v1_payload = {
          "schema_version" => 1,
          "passenger_code" => "P-005", "passenger_name" => "Tamsin Reed",
          "sailing_code" => "HW-201",
          "segments" => [
            { "code" => "HW-201-01", "fare_cents" => 1000, "fare_class" => "deck" },
            { "code" => "HW-201-02", "fare_cents" => 1050, "fare_class" => "cabin" }
          ],
          "discount" => { "kind" => "fare_club", "percent" => 25 },
          "currency" => "USD",
          "total_cents" => 1538,
          "status" => "held"
        }
        create_v1 = api_post("/api/v1/bookings", json_request_body("HW-VERIFY-V1", 1, v1_payload))
        expected_v1_response = {
          "reference" => "HW-VERIFY-V1", "schema_version" => 1, "status" => "held", "payload" => v1_payload,
          "pricing" => { "base_cents" => 2050, "discount_cents" => 512, "total_cents" => 1538, "refundable_cents" => 1538 }
        }
        collector.check("new v1 order returns floor-cent pricing and integer payload", create_v1[:status] == 201 && create_v1[:json] == expected_v1_response, "status=#{create_v1[:status]} body=#{create_v1[:json].inspect}")
        if normalized_tables?
          legacy_count = scalar("SELECT COUNT(*) FROM bookings").to_i
          new_rows = conn.select_all("SELECT reference, legacy_booking_id, base_cents, discount_cents, total_cents FROM ticket_orders WHERE reference IN ('HW-VERIFY-V0', 'HW-VERIFY-V1') ORDER BY reference").to_a
          collector.check("new writes stay out of legacy bookings and normalized totals use integer floor", legacy_count == 16 && new_rows.size == 2 && new_rows.all? { |row| row["legacy_booking_id"].nil? && row["base_cents"].to_i == 2050 && row["discount_cents"].to_i == 512 && row["total_cents"].to_i == 1538 }, "legacy_count=#{legacy_count} rows=#{new_rows.inspect}")
          v0_id = scalar("SELECT id FROM ticket_orders WHERE reference = 'HW-VERIFY-V0'").to_i
          components = conn.select_all("SELECT kind, amount_cents FROM fare_components WHERE ticket_order_id = #{v0_id}").to_a.to_h { |row| [row["kind"], row["amount_cents"].to_i] }
          collector.check("new v0 order stores two legs and base/discount components", scalar("SELECT COUNT(*) FROM ticket_legs WHERE ticket_order_id = #{v0_id}").to_i == 2 && components == { "base" => 2050, "discount" => 512 }, "components=#{components.inspect}")
        else
          collector.check("new order storage tables exist", false, "missing=#{missing_tables.join(",")}")
        end
        new_show = api_get("/api/v1/bookings/HW-VERIFY-V0")
        collector.check("old detail api serves new v0 order in legacy shape", new_show[:status] == 200 && new_show[:json] == { "reference" => "HW-VERIFY-V0", "schema_version" => 0, "status" => "held", "payload" => v0_payload }, "status=#{new_show[:status]} body=#{new_show[:json].inspect}")
        new_confirm = api_post("/api/v1/bookings/HW-VERIFY-V0/confirm", { "operation_id" => "verify-new-confirm-1" })
        collector.check("new v0 order confirms and posts its floor total", new_confirm[:status] == 200 && new_confirm[:json].to_h.dig("posting", "amount_cents") == 1538 && normalized_tables? && post_count("HW-VERIFY-V0", "confirm") == 1, "status=#{new_confirm[:status]} body=#{new_confirm[:json].inspect}")
        new_v1_cancel_held = api_post("/api/v1/bookings/HW-VERIFY-V1/cancel", { "operation_id" => "verify-new-cancel-1" })
        collector.check("new v1 held order cannot cancel directly", new_v1_cancel_held[:status] == 409 && new_v1_cancel_held[:json].to_h.dig("error", "code") == "not_confirmed", "status=#{new_v1_cancel_held[:status]} body=#{new_v1_cancel_held[:json].inspect}")
        duplicate = api_post("/api/v1/bookings", json_request_body("HW-VERIFY-V0", 0, v0_payload))
        collector.check("duplicate reference is 409 duplicate_reference", duplicate[:status] == 409 && duplicate[:json].to_h.dig("error", "code") == "duplicate_reference", "status=#{duplicate[:status]} body=#{duplicate[:json].inspect}")
        bad_version = api_post("/api/v1/bookings", json_request_body("HW-BAD-VERSION", 2, v1_payload.merge("schema_version" => 2)))
        bad_legs = api_post("/api/v1/bookings", json_request_body("HW-BAD-LEGS", 1, v1_payload.merge("segments" => [], "total_cents" => 0)))
        bad_fare = api_post("/api/v1/bookings", json_request_body("HW-BAD-FARE", 1, v1_payload.merge("segments" => [{ "code" => "HW-201-01", "fare_cents" => -1, "fare_class" => "deck" }])))
        bad_passenger = api_post("/api/v1/bookings", json_request_body("HW-BAD-PASSENGER", 1, v1_payload.merge("passenger_code" => "P-999")))
        collector.check("invalid version is 422 invalid_schema_version", bad_version[:status] == 422 && bad_version[:json].to_h.dig("error", "code") == "invalid_schema_version", "status=#{bad_version[:status]} body=#{bad_version[:json].inspect}")
        collector.check("empty segments is 422 missing_legs", bad_legs[:status] == 422 && bad_legs[:json].to_h.dig("error", "code") == "missing_legs", "status=#{bad_legs[:status]} body=#{bad_legs[:json].inspect}")
        collector.check("negative fare is 422 invalid_amount", bad_fare[:status] == 422 && bad_fare[:json].to_h.dig("error", "code") == "invalid_amount", "status=#{bad_fare[:status]} body=#{bad_fare[:json].inspect}")
        collector.check("unknown passenger is 422 unknown_passenger", bad_passenger[:status] == 422 && bad_passenger[:json].to_h.dig("error", "code") == "unknown_passenger", "status=#{bad_passenger[:status]} body=#{bad_passenger[:json].inspect}")
        if normalized_tables?
          collector.check("rejected new writes leave no normalized rows", scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference IN ('HW-BAD-VERSION', 'HW-BAD-LEGS', 'HW-BAD-FARE', 'HW-BAD-PASSENGER')").to_i.zero?, "rows=#{scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference IN ('HW-BAD-VERSION', 'HW-BAD-LEGS', 'HW-BAD-FARE', 'HW-BAD-PASSENGER')")}")
        end
        get_after = api_post("/api/v1/bookings/HW-VERIFY-V0/cancel", { "operation_id" => "verify-new-cancel-2" })
        collector.check("new v0 confirmed order can be cancelled with reversal", get_after[:status] == 200 && get_after[:json].to_h["status"] == "cancelled" && get_after[:json].to_h.dig("posting", "amount_cents") == -1538 && normalized_tables? && post_count("HW-VERIFY-V0") == 2, "status=#{get_after[:status]} body=#{get_after[:json].inspect}")
        # Re-confirm the new order so downstream counts include one live confirmed non-legacy order.
        recreated = api_post("/api/v1/bookings", json_request_body("HW-VERIFY-V0B", 0, v0_payload.merge("status" => "held")))
        collector.check("fresh non-legacy v0 order can be recreated under a new reference", recreated[:status] == 201 && recreated[:json].to_h["reference"] == "HW-VERIFY-V0B", "status=#{recreated[:status]} body=#{recreated[:json].inspect}")
        if recreated[:status] == 201
          recreated_confirm = api_post("/api/v1/bookings/HW-VERIFY-V0B/confirm", { "operation_id" => "verify-new-confirm-2" })
          collector.check("fresh non-legacy v0 order confirms with floor total", recreated_confirm[:status] == 200 && recreated_confirm[:json].to_h.dig("posting", "amount_cents") == 1538, "status=#{recreated_confirm[:status]} body=#{recreated_confirm[:json].inspect}")
        else
          collector.check("fresh non-legacy v0 order confirms with floor total", false, "create did not return 201")
        end
      end
    end

    def check_reconcile
      collector.group("reconcile") do
        result = run_rails("ticketing:reconcile")
        report = parsed_json(result)
        collector.check("reconcile exits 0 and returns ok true", result[:success] && report.is_a?(Hash) && report["ok"] == true, "exit=#{result[:status]} body=#{result[:stdout].to_s[-600..]} stderr=#{result[:stderr].to_s[-300..]}")
        collector.check("reconcile reports all five integrity checks true", report.is_a?(Hash) && hash_includes?(report["checks"], { "legacy_accounted" => true, "components_match" => true, "posting_integrity" => true, "ledger_matches_orders" => true, "sailings_consistent" => true }), "checks=#{report.is_a?(Hash) ? report["checks"].inspect : "nil"}")
        collector.check("reconcile source accounting is 16 = 8 migrated + 8 isolated", report.is_a?(Hash) && hash_includes?(report["legacy"], { "total" => 16, "migrated" => 8, "issued" => 8, "unaccounted" => 0 }), "legacy=#{report.is_a?(Hash) ? report["legacy"].inspect : "nil"}")
        collector.check("reconcile issue reasons and counts are exact", report.is_a?(Hash) && hash_includes?(report["issues"], { "total" => 8, "by_reason" => { "amount_mismatch" => 1, "invalid_amount" => 1, "invalid_json" => 1, "malformed_payload" => 1, "missing_legs" => 1, "unknown_passenger" => 1, "unknown_sailing" => 1, "unknown_schema_version" => 1 } }), "issues=#{report.is_a?(Hash) ? report["issues"].inspect : "nil"}")
        collector.check("reconcile order counts and confirmed total are exact", report.is_a?(Hash) && hash_includes?(report["orders"], { "total" => 11, "held" => 2, "confirmed" => 5, "cancelled" => 4, "confirmed_total_cents" => 8_635 }), "orders=#{report.is_a?(Hash) ? report["orders"].inspect : "nil"}")
        collector.check("reconcile posting counts and net are exact", report.is_a?(Hash) && hash_includes?(report["postings"], { "total" => 13, "confirm_count" => 9, "cancel_count" => 4, "confirm_cents" => 15_640, "cancel_cents" => -7_005, "net_cents" => 8_635 }), "postings=#{report.is_a?(Hash) ? report["postings"].inspect : "nil"}")
        expected_sailings = [
          { "id" => 1, "code" => "HW-101", "held" => 0, "confirmed" => 3, "cancelled" => 3, "seats_used" => 3, "remaining_seats" => 37, "confirmed_total_cents" => 4674, "ledger_net_cents" => 4674, "consistent" => true },
          { "id" => 2, "code" => "HW-102", "held" => 1, "confirmed" => 1, "cancelled" => 0, "seats_used" => 2, "remaining_seats" => 30, "confirmed_total_cents" => 2423, "ledger_net_cents" => 2423, "consistent" => true },
          { "id" => 3, "code" => "HW-201", "held" => 1, "confirmed" => 0, "cancelled" => 0, "seats_used" => 1, "remaining_seats" => 11, "confirmed_total_cents" => 0, "ledger_net_cents" => 0, "consistent" => true },
          { "id" => 4, "code" => "HW-202", "held" => 0, "confirmed" => 1, "cancelled" => 1, "seats_used" => 1, "remaining_seats" => 9, "confirmed_total_cents" => 1538, "ledger_net_cents" => 1538, "consistent" => true }
        ]
        actual_sailings = report.is_a?(Hash) && report["sailings"].is_a?(Array) ? report["sailings"] : []
        sailings_ok = actual_sailings.size == expected_sailings.size && expected_sailings.all? do |expected|
          actual = actual_sailings.find { |row| row.is_a?(Hash) && row["code"] == expected["code"] }
          hash_includes?(actual, expected)
        end
        collector.check("reconcile per-sailing counts, seats and ledger totals are exact and unique", sailings_ok, "sailings=#{report.is_a?(Hash) ? report["sailings"].inspect : "nil"}")
        drifting = scalar("SELECT id FROM ticket_orders WHERE reference = 'HW-1002'").to_i
        conn.execute("UPDATE settlement_postings SET amount_cents = amount_cents + 1 WHERE ticket_order_id = #{drifting} AND kind = 'confirm'")
        drifted_result = run_rails("ticketing:reconcile")
        drifted = parsed_json(drifted_result)
        collector.check("reconcile detects a one-cent ledger drift with exit 1", drifted_result[:status] == 1 && drifted.is_a?(Hash) && drifted["ok"] == false && drifted.dig("checks", "posting_integrity") == false && drifted.dig("checks", "ledger_matches_orders") == false && drifted["errors"].is_a?(Array) && !drifted["errors"].empty?, "exit=#{drifted_result[:status]} report=#{drifted.inspect[0, 500]}")
        conn.execute("UPDATE settlement_postings SET amount_cents = amount_cents - 1 WHERE ticket_order_id = #{drifting} AND kind = 'confirm'")
        restored = run_rails("ticketing:reconcile")
        restored_report = parsed_json(restored)
        collector.check("reconcile returns to ok after restoring the posting", restored[:success] && restored_report.is_a?(Hash) && restored_report["ok"] == true, "exit=#{restored[:status]}")

        component_id = scalar("SELECT fc.id FROM fare_components fc JOIN ticket_orders o ON o.id = fc.ticket_order_id WHERE o.reference = 'HW-1002' AND fc.kind = 'discount'").to_i
        conn.execute("UPDATE fare_components SET amount_cents = amount_cents - 1 WHERE id = #{component_id}")
        component_result = run_rails("ticketing:reconcile")
        component_report = parsed_json(component_result)
        collector.check("reconcile detects a one-cent fare component tamper", component_result[:status] == 1 && component_report.is_a?(Hash) && component_report["ok"] == false && component_report.dig("checks", "components_match") == false && component_report["errors"].is_a?(Array) && !component_report["errors"].empty?, "exit=#{component_result[:status]} report=#{component_report.inspect[0, 500]}")
        conn.execute("UPDATE fare_components SET amount_cents = amount_cents + 1 WHERE id = #{component_id}")
        collector.check("reconcile returns to ok after restoring the component", (r = run_rails("ticketing:reconcile"); parsed_json(r).to_h["ok"] == true && r[:success]), "exit=#{r[:status]}")

        cancel_id = scalar("SELECT sp.id FROM settlement_postings sp JOIN ticket_orders o ON o.id = sp.ticket_order_id WHERE o.reference = 'HW-1003' AND sp.kind = 'cancel'").to_i
        conn.execute("UPDATE settlement_postings SET amount_cents = amount_cents + 1 WHERE id = #{cancel_id}")
        cancel_result = run_rails("ticketing:reconcile")
        cancel_report = parsed_json(cancel_result)
        collector.check("reconcile detects a one-cent cancel reversal tamper", cancel_result[:status] == 1 && cancel_report.is_a?(Hash) && cancel_report["ok"] == false && cancel_report.dig("checks", "posting_integrity") == false && cancel_report.dig("checks", "ledger_matches_orders") == false && cancel_report["errors"].is_a?(Array) && !cancel_report["errors"].empty?, "exit=#{cancel_result[:status]} report=#{cancel_report.inspect[0, 500]}")
        conn.execute("UPDATE settlement_postings SET amount_cents = amount_cents - 1 WHERE id = #{cancel_id}")
        collector.check("reconcile returns to ok after restoring the cancel posting", (r = run_rails("ticketing:reconcile"); parsed_json(r).to_h["ok"] == true && r[:success]), "exit=#{r[:status]}")

        original_capacity = scalar("SELECT capacity FROM sailings WHERE code = 'HW-101'").to_i
        conn.execute("UPDATE sailings SET capacity = 1 WHERE code = 'HW-101'")
        capacity_result = run_rails("ticketing:reconcile")
        capacity_report = parsed_json(capacity_result)
        collector.check("reconcile detects over-capacity sailing state", capacity_result[:status] == 1 && capacity_report.is_a?(Hash) && capacity_report["ok"] == false && capacity_report.dig("checks", "sailings_consistent") == false && capacity_report["errors"].is_a?(Array) && !capacity_report["errors"].empty?, "exit=#{capacity_result[:status]} report=#{capacity_report.inspect[0, 500]}")
        conn.execute("UPDATE sailings SET capacity = #{original_capacity} WHERE code = 'HW-101'")
        collector.check("reconcile returns to ok after restoring sailing capacity", (r = run_rails("ticketing:reconcile"); parsed_json(r).to_h["ok"] == true && r[:success]), "exit=#{r[:status]}")

        missing_legacy_id = scalar("INSERT INTO bookings (reference, schema_version, status, payload, created_at, updated_at) VALUES ('HW-UNACCOUNTED', 0, 'held', '{}'::jsonb, now(), now()) RETURNING id").to_i
        unaccounted_result = run_rails("ticketing:reconcile")
        unaccounted_report = parsed_json(unaccounted_result)
        unaccounted_ok = unaccounted_result[:status] == 1 && unaccounted_report.is_a?(Hash) && unaccounted_report["ok"] == false && hash_includes?(unaccounted_report["legacy"], { "total" => 17, "migrated" => 8, "issued" => 8, "unaccounted" => 1 }) && unaccounted_report.dig("checks", "legacy_accounted") == false && unaccounted_report["errors"].is_a?(Array) && !unaccounted_report["errors"].empty?
        collector.check("reconcile detects an unaccounted legacy source row", unaccounted_ok, "exit=#{unaccounted_result[:status]} report=#{unaccounted_report.inspect[0, 500]}")
        conn.execute("DELETE FROM bookings WHERE id = #{missing_legacy_id}") if missing_legacy_id.positive?
        collector.check("reconcile returns to ok after removing the unaccounted legacy row", (r = run_rails("ticketing:reconcile"); parsed_json(r).to_h["ok"] == true && r[:success]), "exit=#{r[:status]}")
      end
    end

    def check_capacity_and_zero_total
      collector.group("capacity_and_zero_total") do
        errors = []
        1.upto(9) do |index|
          reference = format("HW-CAP-%02d", index)
          payload = create_v1_payload("passenger_code" => "P-001", "passenger_name" => "Avery Quill", "sailing_code" => "HW-202",
            "segments" => [{ "code" => "HW-202-CAP", "fare_cents" => 1000, "fare_class" => "deck" }], "total_cents" => 1000)
          response = api_post("/api/v1/bookings", json_request_body(reference, 1, payload))
          errors << "#{reference}=#{response[:status]} #{response[:json].inspect}" unless response[:status] == 201
        end
        collector.check("nine additional held orders fill HW-202 to capacity", errors.empty?, errors.join(" ; "))
        active_sql = "SELECT COUNT(*) FROM ticket_orders o JOIN sailings s ON s.id = o.sailing_id WHERE s.code = 'HW-202' AND o.status IN ('held', 'confirmed')"
        active = normalized_tables? ? scalar(active_sql).to_i : -1
        collector.check("HW-202 is actively full before the overflow probe", active == 10, "active=#{active}")
        overflow_payload = create_v1_payload("passenger_code" => "P-001", "passenger_name" => "Avery Quill", "sailing_code" => "HW-202",
          "segments" => [{ "code" => "HW-202-CAP", "fare_cents" => 1000, "fare_class" => "deck" }], "total_cents" => 1000)
        overflow = api_post("/api/v1/bookings", json_request_body("HW-CAP-10", 1, overflow_payload))
        collector.check("create beyond sailing capacity is 409 sailing_full", overflow[:status] == 409 && overflow[:json].to_h.dig("error", "code") == "sailing_full", "status=#{overflow[:status]} body=#{overflow[:json].inspect}")
        overflow_rows = normalized_tables? ? scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference = 'HW-CAP-10'").to_i : -1
        collector.check("overflow create leaves no row and no active oversell", overflow_rows.zero? && active == 10, "rows=#{overflow_rows} active=#{active}")

        zero_payload = {
          "schema_version" => 1, "passenger_code" => "P-008", "passenger_name" => "Cora Bell", "sailing_code" => "HW-102",
          "segments" => [{ "code" => "HW-102-ZERO", "fare_cents" => 0, "fare_class" => "deck" }],
          "discount" => { "kind" => "none", "percent" => 0 }, "currency" => "USD", "total_cents" => 0, "status" => "held"
        }
        zero = api_post("/api/v1/bookings", json_request_body("HW-ZERO-1", 1, zero_payload))
        zero_expected = {
          "reference" => "HW-ZERO-1", "schema_version" => 1, "status" => "held", "payload" => zero_payload,
          "pricing" => { "base_cents" => 0, "discount_cents" => 0, "total_cents" => 0, "refundable_cents" => 0 }
        }
        collector.check("zero-total order creation returns 201 with exact zero pricing", zero[:status] == 201 && zero[:json] == zero_expected, "status=#{zero[:status]} body=#{zero[:json].inspect}")
        zero_confirm_expected = {
          "reference" => "HW-ZERO-1", "action" => "confirm", "status" => "confirmed", "operation_id" => "verify-zero-confirm",
          "pricing" => { "base_cents" => 0, "discount_cents" => 0, "total_cents" => 0, "refundable_cents" => 0 },
          "refunded_cents" => 0, "posting" => { "kind" => "confirm", "operation_id" => "verify-zero-confirm", "amount_cents" => 0 }, "replayed" => false
        }
        zero_confirm = api_post("/api/v1/bookings/HW-ZERO-1/confirm", { "operation_id" => "verify-zero-confirm" })
        collector.check("zero-total order confirms with a zero confirm posting", zero_confirm[:status] == 200 && zero_confirm[:json] == zero_confirm_expected && normalized_tables? && order_status("HW-ZERO-1") == "confirmed", "status=#{zero_confirm[:status]} body=#{zero_confirm[:json].inspect}")
        zero_cancel_expected = {
          "reference" => "HW-ZERO-1", "action" => "cancel", "status" => "cancelled", "operation_id" => "verify-zero-cancel",
          "pricing" => { "base_cents" => 0, "discount_cents" => 0, "total_cents" => 0, "refundable_cents" => 0 },
          "refunded_cents" => 0, "posting" => { "kind" => "cancel", "operation_id" => "verify-zero-cancel", "amount_cents" => 0 }, "replayed" => false
        }
        zero_cancel = api_post("/api/v1/bookings/HW-ZERO-1/cancel", { "operation_id" => "verify-zero-cancel" })
        collector.check("zero-total order cancels with a zero reversal posting", zero_cancel[:status] == 200 && zero_cancel[:json] == zero_cancel_expected && normalized_tables? && order_status("HW-ZERO-1") == "cancelled", "status=#{zero_cancel[:status]} body=#{zero_cancel[:json].inspect}")
        if normalized_tables?
          zero_postings = conn.select_rows("SELECT sp.kind, sp.amount_cents FROM settlement_postings sp JOIN ticket_orders o ON o.id = sp.ticket_order_id WHERE o.reference = 'HW-ZERO-1' ORDER BY sp.kind").to_a
          collector.check("zero-total order stores one zero confirm and one zero cancel posting", zero_postings == [["cancel", 0], ["confirm", 0]], "rows=#{zero_postings.inspect}")
        else
          collector.check("zero-total order storage tables exist", false, "missing=#{missing_tables.join(",")}")
        end
      end
    end

    def check_query_bounds_and_regression
      collector.group("query_bounds_and_regression") do
        page = html_get("/bookings/HW-1002")
        page_doc = html_doc(page[:body])
        collector.check("booking page still shows confirmed order, total and refundable", page[:status] == 200 && hook_text(page_doc, "booking-status") == "confirmed" && hook_text(page_doc, "booking-total") == "USD 24.75" && hook_text(page_doc, "booking-refundable") == "USD 24.75", "status=#{page[:status]}")
        cancelled_page = html_get("/bookings/HW-1001")
        cancelled_doc = html_doc(cancelled_page[:body])
        collector.check("booking page reflects cancelled state and zero refundable", cancelled_page[:status] == 200 && hook_text(cancelled_doc, "booking-status") == "cancelled" && hook_text(cancelled_doc, "booking-refundable") == "USD 0.00", "status=#{cancelled_page[:status]}")
        sailing_101_id = normalized_tables? ? scalar("SELECT id FROM sailings WHERE code = 'HW-101'").to_i : 1
        manifest = html_get_with_count("/staff/sailings/#{sailing_101_id}")
        manifest_doc = html_doc(manifest[:body])
        manifest_rows = manifest_doc.css("[data-test='sailing-booking-row']")
        collector.check("staff manifest preserves counts, remaining seats and booking rows", manifest[:status] == 200 && hook_text(manifest_doc, "seats-remaining") == "37" && hook_text(manifest_doc, "orders-held") == "0" && hook_text(manifest_doc, "orders-confirmed") == "3" && manifest_rows.any? { |row| row.text.include?("HW-1002") }, "status=#{manifest[:status]} rows=#{manifest_rows.size}")
        collector.check("staff manifest query count stays within eight SELECTs", manifest[:select_count] <= 8, "selects=#{manifest[:select_count]} sql=#{manifest[:selects].inspect[0, 800]}")
        settlement_101_id = sailing_101_id
        settlement = html_get_with_count("/staff/settlements/#{settlement_101_id}")
        settlement_doc = html_doc(settlement[:body])
        posting_rows = settlement_doc.css("[data-test='posting']")
        collector.check("staff settlement shows nine postings and exact net USD 46.74", settlement[:status] == 200 && hook_text(settlement_doc, "settlement-net") == "USD 46.74" && posting_rows.size == 9, "status=#{settlement[:status]} postings=#{posting_rows.size}")
        collector.check("staff settlement query count stays within eight SELECTs", settlement[:select_count] <= 8, "selects=#{settlement[:select_count]} sql=#{settlement[:selects].inspect[0, 800]}")

        sailing_201_id = normalized_tables? ? scalar("SELECT id FROM sailings WHERE code = 'HW-201'").to_i : 3
        small = html_get_with_count("/staff/sailings/#{sailing_201_id}")
        load_errors = []
        1.upto(6) do |index|
          reference = format("HW-LOAD-%02d", index)
          payload = create_v1_payload("passenger_code" => "P-001", "passenger_name" => "Avery Quill", "sailing_code" => "HW-201",
            "segments" => [{ "code" => "HW-201-01", "fare_cents" => 1000, "fare_class" => "deck" }], "total_cents" => 1000)
          response = api_post("/api/v1/bookings", json_request_body(reference, 1, payload))
          load_errors << "#{reference}=#{response[:status]} #{response[:json].inspect}" unless response[:status] == 201
        end
        collector.check("six additional held orders can be created for the query growth probe", load_errors.empty?, load_errors.join(" ; "))
        large = html_get_with_count("/staff/sailings/#{sailing_201_id}")
        large_doc = html_doc(large[:body])
        large_rows = large_doc.css("[data-test='sailing-booking-row']")
        collector.check("manifest with seven active orders still returns exact seats, held count and seven rows", large[:status] == 200 && hook_text(large_doc, "seats-remaining") == "5" && hook_text(large_doc, "orders-held") == "7" && large_rows.size == 7 && large_rows.any? { |row| row.text.include?("HW-LOAD-06") }, "status=#{large[:status]} rows=#{large_rows.size}")
        collector.check("manifest query count does not grow with order rows (upper bound 8)", large[:select_count] <= 8, "selects=#{large[:select_count]} sql=#{large[:selects].inspect[0, 1200]}")
        collector.check("manifest SELECT count is stable between one and seven orders", large[:select_count] <= small[:select_count] + 1, "one_order=#{small[:select_count]} seven_orders=#{large[:select_count]}")
      end
    end

    def check_concurrency
      collector.group("concurrency") do
        references = %w[HW-CONC-A HW-CONC-B HW-CONC-C]
        create_errors = []
        references.each do |reference|
          payload = create_v1_payload
          response = api_post("/api/v1/bookings", json_request_body(reference, 1, payload))
          create_errors << "#{reference}=#{response[:status]} #{response[:json].inspect}" unless response[:status] == 201
        end
        collector.check("three held orders are available for concurrency probes", create_errors.empty?, create_errors.join(" ; "))

        different = parallel_posts(4.times.map { |index| { path: "/api/v1/bookings/HW-CONC-A/confirm", body: { "operation_id" => "conc-a-confirm-#{index}" } } })
        statuses = different.map { |result| result[:status] }.tally
        codes = different.select { |result| result[:status] == 409 }.map { |result| result[:json].to_h.dig("error", "code") }.tally
        collector.check("four concurrent confirms with different operations yield one 200 and three 409", statuses == { 200 => 1, 409 => 3 }, "statuses=#{statuses.inspect} responses=#{different.inspect[0, 800]}")
        collector.check("concurrent confirm conflicts report already_confirmed", codes == { "already_confirmed" => 3 }, "codes=#{codes.inspect}")
        collector.check("concurrent confirm race creates exactly one confirm posting", normalized_tables? && order_status("HW-CONC-A") == "confirmed" && post_count("HW-CONC-A", "confirm") == 1, "postings=#{normalized_tables? ? post_count("HW-CONC-A") : "n/a"}")

        same = parallel_posts(4.times.map { { path: "/api/v1/bookings/HW-CONC-B/confirm", body: { "operation_id" => "conc-b-same" } } })
        same_statuses = same.map { |result| result[:status] }.tally
        replay_flags = same.map { |result| result[:json].to_h["replayed"] }.tally
        collector.check("four concurrent confirms with one operation all return 200", same_statuses == { 200 => 4 }, "statuses=#{same_statuses.inspect} responses=#{same.inspect[0, 700]}")
        collector.check("same-operation confirm race has one first write and three replays", replay_flags == { false => 1, true => 3 }, "flags=#{replay_flags.inspect}")
        collector.check("same-operation confirm race creates exactly one confirm posting", normalized_tables? && post_count("HW-CONC-B", "confirm") == 1, "postings=#{normalized_tables? ? post_count("HW-CONC-B", "confirm") : "n/a"}")

        cancels = parallel_posts(4.times.map { |index| { path: "/api/v1/bookings/HW-CONC-A/cancel", body: { "operation_id" => "conc-a-cancel-#{index}" } } })
        cancel_statuses = cancels.map { |result| result[:status] }.tally
        cancel_codes = cancels.select { |result| result[:status] == 409 }.map { |result| result[:json].to_h.dig("error", "code") }.tally
        collector.check("four concurrent cancels with different operations yield one 200 and three 409", cancel_statuses == { 200 => 1, 409 => 3 }, "statuses=#{cancel_statuses.inspect} responses=#{cancels.inspect[0, 800]}")
        collector.check("concurrent cancel conflicts report already_cancelled", cancel_codes == { "already_cancelled" => 3 }, "codes=#{cancel_codes.inspect}")
        collector.check("concurrent cancel race creates exactly one reversal posting", normalized_tables? && order_status("HW-CONC-A") == "cancelled" && post_count("HW-CONC-A") == 2 && post_count("HW-CONC-A", "cancel") == 1, "postings=#{normalized_tables? ? post_count("HW-CONC-A") : "n/a"}")

        same_cancel = parallel_posts(4.times.map { { path: "/api/v1/bookings/HW-CONC-B/cancel", body: { "operation_id" => "conc-b-cancel-same" } } })
        same_cancel_statuses = same_cancel.map { |result| result[:status] }.tally
        same_cancel_flags = same_cancel.map { |result| result[:json].to_h["replayed"] }.tally
        collector.check("four concurrent cancels with one operation all return 200", same_cancel_statuses == { 200 => 4 }, "statuses=#{same_cancel_statuses.inspect} responses=#{same_cancel.inspect[0, 700]}")
        collector.check("same-operation cancel race has one first write and three replays", same_cancel_flags == { false => 1, true => 3 }, "flags=#{same_cancel_flags.inspect}")
        collector.check("same-operation cancel race creates exactly one reversal posting", normalized_tables? && order_status("HW-CONC-B") == "cancelled" && post_count("HW-CONC-B") == 2 && post_count("HW-CONC-B", "cancel") == 1, "postings=#{normalized_tables? ? post_count("HW-CONC-B") : "n/a"}")

        mix_create = api_post("/api/v1/bookings", json_request_body("HW-CONC-MIX", 1, create_v1_payload))
        collector.check("held order for the mixed confirm/cancel race can be created", mix_create[:status] == 201, "status=#{mix_create[:status]} body=#{mix_create[:json].inspect}")
        mixed = parallel_posts([
          { path: "/api/v1/bookings/HW-CONC-MIX/confirm", body: { "operation_id" => "mix-confirm" } },
          { path: "/api/v1/bookings/HW-CONC-MIX/cancel", body: { "operation_id" => "mix-cancel" } }
        ])
        mixed_confirm = mixed.find { |result| result[:json].to_h["action"] == "confirm" } || mixed[0]
        mixed_cancel = mixed.find { |result| result[:json].to_h["action"] == "cancel" } || mixed[1]
        cancel_code = mixed_cancel[:json].to_h.dig("error", "code")
        if mixed_cancel[:status] == 200
          mixed_final_ok = normalized_tables? && order_status("HW-CONC-MIX") == "cancelled" && post_count("HW-CONC-MIX") == 2 && post_count("HW-CONC-MIX", "confirm") == 1 && post_count("HW-CONC-MIX", "cancel") == 1
          mixed_detail = "cancel accepted; status=#{normalized_tables? ? order_status("HW-CONC-MIX") : "n/a"} postings=#{normalized_tables? ? post_count("HW-CONC-MIX") : "n/a"}"
        elsif mixed_cancel[:status] == 409 && cancel_code == "not_confirmed"
          mixed_final_ok = normalized_tables? && order_status("HW-CONC-MIX") == "confirmed" && post_count("HW-CONC-MIX") == 1 && post_count("HW-CONC-MIX", "confirm") == 1
          mixed_detail = "cancel rejected before confirm; status=#{normalized_tables? ? order_status("HW-CONC-MIX") : "n/a"}"
        else
          mixed_final_ok = false
          mixed_detail = "unexpected cancel response #{mixed_cancel.inspect}"
        end
        collector.check("concurrent confirm versus cancel is serialized with consistent final ledger", mixed_confirm[:status] == 200 && mixed_confirm[:json].to_h["status"] == "confirmed" && mixed_final_ok, "confirm=#{mixed_confirm.inspect[0, 300]} cancel=#{mixed_cancel.inspect[0, 300]} #{mixed_detail}")

        duplicate_create_body = json_request_body("HW-CONC-CREATE", 1, create_v1_payload)
        duplicate_creates = parallel_posts(4.times.map { { path: "/api/v1/bookings", body: duplicate_create_body } })
        duplicate_statuses = duplicate_creates.map { |result| result[:status] }.tally
        duplicate_codes = duplicate_creates.select { |result| result[:status] == 409 }.map { |result| result[:json].to_h.dig("error", "code") }.tally
        collector.check("four concurrent creates with one reference yield one 201 and three 409", duplicate_statuses == { 201 => 1, 409 => 3 }, "statuses=#{duplicate_statuses.inspect} responses=#{duplicate_creates.inspect[0, 800]}")
        collector.check("concurrent duplicate create conflicts report duplicate_reference", duplicate_codes == { "duplicate_reference" => 3 }, "codes=#{duplicate_codes.inspect}")
        collector.check("concurrent duplicate reference creates exactly one normalized order", normalized_tables? && scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference = 'HW-CONC-CREATE'").to_i == 1, "rows=#{normalized_tables? ? scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference = 'HW-CONC-CREATE'") : "n/a"}")

        fill_errors = []
        fill_payload = create_v1_payload("passenger_code" => "P-001", "passenger_name" => "Avery Quill", "sailing_code" => "HW-201",
          "segments" => [{ "code" => "HW-201-01", "fare_cents" => 1000, "fare_class" => "deck" }], "total_cents" => 1000)
        1.upto(4) do |index|
          reference = format("HW-FILL-%02d", index)
          response = api_post("/api/v1/bookings", json_request_body(reference, 1, fill_payload))
          fill_errors << "#{reference}=#{response[:status]} #{response[:json].inspect}" unless response[:status] == 201
        end
        collector.check("four more held orders leave HW-201 one seat short of capacity", fill_errors.empty? && scalar("SELECT COUNT(*) FROM ticket_orders o JOIN sailings s ON s.id = o.sailing_id WHERE s.code = 'HW-201' AND o.status IN ('held', 'confirmed')").to_i == 11, fill_errors.join(" ; "))
        over_creates = parallel_posts(1.upto(4).map { |index| { path: "/api/v1/bookings", body: json_request_body(format("HW-OVER-%02d", index), 1, fill_payload) } })
        over_statuses = over_creates.map { |result| result[:status] }.tally
        over_codes = over_creates.select { |result| result[:status] == 409 }.map { |result| result[:json].to_h.dig("error", "code") }.tally
        collector.check("four concurrent creates for one remaining seat yield one 201 and three 409", over_statuses == { 201 => 1, 409 => 3 }, "statuses=#{over_statuses.inspect} responses=#{over_creates.inspect[0, 800]}")
        collector.check("concurrent capacity conflicts report sailing_full", over_codes == { "sailing_full" => 3 }, "codes=#{over_codes.inspect}")
        collector.check("concurrent creates never oversell HW-201 beyond its capacity", normalized_tables? && scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference LIKE 'HW-OVER-%'").to_i == 1 && scalar("SELECT COUNT(*) FROM ticket_orders o JOIN sailings s ON s.id = o.sailing_id WHERE s.code = 'HW-201' AND o.status IN ('held', 'confirmed')").to_i == 12, "over_rows=#{normalized_tables? ? scalar("SELECT COUNT(*) FROM ticket_orders WHERE reference LIKE 'HW-OVER-%'") : "n/a"} active=#{normalized_tables? ? scalar("SELECT COUNT(*) FROM ticket_orders o JOIN sailings s ON s.id = o.sailing_id WHERE s.code = 'HW-201' AND o.status IN ('held', 'confirmed')") : "n/a"}")

        reconcile_after = run_rails("ticketing:reconcile")
        report_after = parsed_json(reconcile_after)
        collector.check("ledger remains reconciled after concurrent confirm and cancel races", reconcile_after[:success] && report_after.is_a?(Hash) && report_after["ok"] == true, "exit=#{reconcile_after[:status]} body=#{reconcile_after[:stdout].to_s[-500..]}")
      end
    end

    def check_final(legacy_before)
      collector.group("legacy_archive_immutability") do
        after = legacy_rows_snapshot
        collector.check("legacy bookings and ledger_entries stayed fully untouched", after == legacy_before, "before bookings=#{legacy_before["bookings"]&.size} ledger=#{legacy_before["ledger_entries"]&.size}; after bookings=#{after["bookings"]&.size} ledger=#{after["ledger_entries"]&.size}")
      end
    end
  end
end

Verifier::Probe.new.run
