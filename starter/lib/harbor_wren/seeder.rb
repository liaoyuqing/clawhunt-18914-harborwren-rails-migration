module HarborWren
  class Seeder
    SAILINGS = [
      { code: "HW-101", route: "Pier Nine to Lantern Cay", departs_at: Time.utc(2027, 1, 15, 8, 30), capacity: 40 },
      { code: "HW-102", route: "Saltmarsh Quay to Ember Island", departs_at: Time.utc(2027, 1, 16, 9, 15), capacity: 32 },
      { code: "HW-201", route: "Copper Dock to North Beacon", departs_at: Time.utc(2027, 2, 1, 10, 0), capacity: 12 },
      { code: "HW-202", route: "Willow Pier to Glass Harbor", departs_at: Time.utc(2027, 2, 2, 11, 45), capacity: 10 }
    ].freeze

    PASSENGERS = {
      "P-001" => "Avery Quill",
      "P-002" => "Mira Vale",
      "P-003" => "Juno Fenwick",
      "P-004" => "Rook Marlow",
      "P-005" => "Tamsin Reed",
      "P-006" => "Orin Pike",
      "P-007" => "Sable Wynn",
      "P-008" => "Cora Bell"
    }.freeze

    GOOD_ROWS = [
      { reference: "HW-1001", version: 0, status: "held", passenger: "P-001", sailing: "HW-101",
        legs: [["HW-101-01", "12.50", "deck"], ["HW-101-02", "7.25", "cabin"]], discount: ["islander", 15], total: 1679 },
      { reference: "HW-1002", version: 1, status: "confirmed", passenger: "P-002", sailing: "HW-101",
        legs: [["HW-101-01", 1800, "deck"], ["HW-101-02", 950, "cabin"]], discount: ["student", 10], total: 2475 },
      { reference: "HW-1003", version: 0, status: "cancelled", passenger: "P-003", sailing: "HW-101",
        legs: [["HW-101-01", "15.00", "deck"], ["HW-101-02", "5.50", "cabin"]], discount: ["islander", 25], total: 1538 },
      { reference: "HW-1004", version: 1, status: "held", passenger: "P-004", sailing: "HW-101",
        legs: [["HW-101-01", 1200, "deck"], ["HW-101-02", 300, "cabin"]], discount: ["fare_club", 20], total: 1200 },
      { reference: "HW-1005", version: 0, status: "confirmed", passenger: "P-005", sailing: "HW-101",
        legs: [["HW-101-01", "9.99", "deck"]], discount: ["none", 0], total: 999 },
      { reference: "HW-1006", version: 1, status: "cancelled", passenger: "P-006", sailing: "HW-101",
        legs: [["HW-101-01", 2100, "deck"], ["HW-101-02", 400, "cabin"]], discount: ["student", 10], total: 2250 },
      { reference: "HW-1101", version: 1, status: "confirmed", passenger: "P-007", sailing: "HW-102",
        legs: [["HW-102-01", 1650, "deck"], ["HW-102-02", 1200, "cabin"]], discount: ["fare_club", 15], total: 2423 },
      { reference: "HW-1102", version: 0, status: "held", passenger: "P-008", sailing: "HW-102",
        legs: [["HW-102-01", "10.00", "deck"]], discount: ["student", 10], total: 900 }
    ].freeze

    BAD_ROWS = [
      { reference: "HW-BAD-01", version: 0, passenger: "P-001", sailing: "HW-101", raw: %({"schema_version":0,"passenger":), payload: nil },
      { reference: "HW-BAD-02", version: 2, passenger: "P-001", sailing: "HW-101",
        payload: { "schema_version" => 2, "passenger" => { "code" => "P-001", "name" => "Avery Quill" }, "sailing" => { "code" => "HW-101", "route" => "Pier Nine to Lantern Cay" }, "ticket" => { "legs" => [] }, "discount" => { "type" => "none", "percent" => 0 }, "total" => "0.00", "status" => "held" } },
      { reference: "HW-BAD-03", version: 1, passenger: "P-002", sailing: "HW-101",
        payload: { "schema_version" => 1, "passenger_code" => "P-002", "passenger_name" => "Mira Vale", "sailing_code" => "HW-101", "segments" => [], "discount" => { "kind" => "none", "percent" => 0 }, "currency" => "USD", "total_cents" => 0, "status" => "held" } },
      { reference: "HW-BAD-04", version: 0, passenger: "P-001", sailing: "HW-101",
        payload: { "schema_version" => 0, "passenger" => { "code" => "P-001", "name" => "Avery Quill" }, "sailing" => { "code" => "HW-101", "route" => "Pier Nine to Lantern Cay" }, "ticket" => { "legs" => [{ "segment" => "HW-101-01", "fare" => "-1.00", "class" => "deck" }] }, "discount" => { "type" => "none", "percent" => 0 }, "total" => "-1.00", "status" => "held" } },
      { reference: "HW-BAD-05", version: 1, passenger: "P-007", sailing: "HW-999",
        payload: { "schema_version" => 1, "passenger_code" => "P-007", "passenger_name" => "Sable Wynn", "sailing_code" => "HW-999", "segments" => [{ "code" => "HW-999-01", "fare_cents" => 1000, "fare_class" => "deck" }], "discount" => { "kind" => "none", "percent" => 0 }, "currency" => "USD", "total_cents" => 1000, "status" => "held" } },
      { reference: "HW-BAD-06", version: 0, passenger: "P-999", sailing: "HW-102",
        payload: { "schema_version" => 0, "passenger" => { "code" => "P-999", "name" => "Unlisted Guest" }, "sailing" => { "code" => "HW-102", "route" => "Saltmarsh Quay to Ember Island" }, "ticket" => { "legs" => [{ "segment" => "HW-102-01", "fare" => "10.00", "class" => "deck" }] }, "discount" => { "type" => "none", "percent" => 0 }, "total" => "10.00", "status" => "held" } },
      { reference: "HW-BAD-07", version: 1, passenger: "P-008", sailing: "HW-102",
        payload: { "schema_version" => 1, "passenger_code" => "P-008", "passenger_name" => "Cora Bell", "sailing_code" => "HW-102", "segments" => [{ "code" => "HW-102-01", "fare_cents" => 1500, "fare_class" => "deck" }], "discount" => { "kind" => "student", "percent" => 10 }, "currency" => "USD", "total_cents" => 1300, "status" => "held" } },
      { reference: "HW-BAD-08", version: 0, passenger: "P-001", sailing: "HW-101", payload: [] }
    ].freeze

    class << self
      def reset!
        connection = ActiveRecord::Base.connection
        tables = %w[settlement_postings fare_components ticket_legs ticket_orders migration_issues migration_runs ledger_entries bookings passengers sailings]
        present = tables.select { |table| connection.table_exists?(table) }
        connection.execute("TRUNCATE TABLE #{present.join(", ")} RESTART IDENTITY CASCADE") if present.any?
        seed_sailings
        seed_passengers
        seed_good_rows
        seed_bad_rows
        refresh_starter_seat_counters
      end

      private

      def seed_sailings
        SAILINGS.each do |row|
          Sailing.create!(code: row[:code], route_name: row[:route], departs_at: row[:departs_at], capacity: row[:capacity], seats_taken: 0)
        end
      end

      def seed_passengers
        PASSENGERS.each { |code, name| Passenger.create!(code: code, display_name: name) }
      end

      def seed_good_rows
        GOOD_ROWS.each do |row|
          passenger = Passenger.find_by!(code: row[:passenger])
          sailing = Sailing.find_by!(code: row[:sailing])
          payload = build_payload(row, "confirmed_if_needed")
          if row[:status] == "cancelled"
            booking = Booking.create!(reference: row[:reference], schema_version: row[:version], status: "confirmed",
              passenger: passenger, sailing: sailing, payload: payload.merge("status" => "confirmed"))
            booking.update!(status: "cancelled", payload: payload.merge("status" => "cancelled"))
          else
            Booking.create!(reference: row[:reference], schema_version: row[:version], status: row[:status],
              passenger: passenger, sailing: sailing, payload: payload.merge("status" => row[:status]))
          end
        end
      end

      def seed_bad_rows
        BAD_ROWS.each do |row|
          booking = Booking.new(reference: row[:reference], schema_version: row[:version], status: "held",
            passenger: nil, sailing: nil,
            payload: row[:payload], raw_payload: row[:raw])
          booking.save!(validate: false)
        end
      end

      def refresh_starter_seat_counters
        Sailing.find_each do |sailing|
          active = Booking.where(sailing_id: sailing.id, status: %w[held confirmed]).count
          sailing.update!(seats_taken: active)
        end
      end

      def build_payload(row, _status_marker)
        passenger = Passenger.find_by!(code: row[:passenger])
        sailing = Sailing.find_by!(code: row[:sailing])
        if row[:version] == 0
          {
            "schema_version" => 0,
            "passenger" => { "code" => passenger.code, "name" => passenger.display_name },
            "sailing" => { "code" => sailing.code, "route" => sailing.route_name },
            "ticket" => { "legs" => row[:legs].map { |code, fare, fare_class| { "segment" => code, "fare" => fare, "class" => fare_class } } },
            "discount" => { "type" => row[:discount][0], "percent" => row[:discount][1] },
            "total" => format_cents(row[:total]),
            "status" => row[:status]
          }
        else
          {
            "schema_version" => 1,
            "passenger_code" => passenger.code,
            "passenger_name" => passenger.display_name,
            "sailing_code" => sailing.code,
            "segments" => row[:legs].map { |code, fare, fare_class| { "code" => code, "fare_cents" => fare, "fare_class" => fare_class } },
            "discount" => { "kind" => row[:discount][0], "percent" => row[:discount][1] },
            "currency" => "USD",
            "total_cents" => row[:total],
            "status" => row[:status]
          }
        end
      end

      def format_cents(cents)
        format("%d.%02d", cents / 100, cents % 100)
      end
    end
  end
end
