class CreateHarborwrenLegacy < ActiveRecord::Migration[7.2]
  def change
    create_table :sailings do |t|
      t.string :code, null: false
      t.string :route_name, null: false
      t.datetime :departs_at, null: false
      t.integer :capacity, null: false
      t.integer :seats_taken, null: false, default: 0
      t.timestamps
    end
    add_index :sailings, :code, unique: true

    create_table :passengers do |t|
      t.string :code, null: false
      t.string :display_name, null: false
      t.timestamps
    end
    add_index :passengers, :code, unique: true

    create_table :bookings do |t|
      t.string :reference, null: false
      t.integer :schema_version, null: false, default: 0
      t.string :status, null: false, default: "held"
      t.references :sailing, foreign_key: true
      t.references :passenger, foreign_key: true
      t.jsonb :payload
      t.text :raw_payload
      t.timestamps
    end
    add_index :bookings, :reference, unique: true

    create_table :ledger_entries do |t|
      t.references :booking, null: false, foreign_key: true
      t.string :kind, null: false
      t.integer :amount_cents, null: false
      t.timestamps
    end
  end
end
