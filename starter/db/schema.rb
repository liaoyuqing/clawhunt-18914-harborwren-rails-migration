# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.2].define(version: 2026_01_01_000000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "bookings", force: :cascade do |t|
    t.string "reference", null: false
    t.integer "schema_version", default: 0, null: false
    t.string "status", default: "held", null: false
    t.bigint "sailing_id"
    t.bigint "passenger_id"
    t.jsonb "payload"
    t.text "raw_payload"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["passenger_id"], name: "index_bookings_on_passenger_id"
    t.index ["reference"], name: "index_bookings_on_reference", unique: true
    t.index ["sailing_id"], name: "index_bookings_on_sailing_id"
  end

  create_table "ledger_entries", force: :cascade do |t|
    t.bigint "booking_id", null: false
    t.string "kind", null: false
    t.integer "amount_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["booking_id"], name: "index_ledger_entries_on_booking_id"
  end

  create_table "passengers", force: :cascade do |t|
    t.string "code", null: false
    t.string "display_name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_passengers_on_code", unique: true
  end

  create_table "sailings", force: :cascade do |t|
    t.string "code", null: false
    t.string "route_name", null: false
    t.datetime "departs_at", null: false
    t.integer "capacity", null: false
    t.integer "seats_taken", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_sailings_on_code", unique: true
  end

  add_foreign_key "bookings", "passengers"
  add_foreign_key "bookings", "sailings"
  add_foreign_key "ledger_entries", "bookings"
end
