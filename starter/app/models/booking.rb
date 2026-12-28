class Booking < ApplicationRecord
  SCHEMA_VERSIONS = [0, 1].freeze
  STATUSES = %w[held confirmed cancelled].freeze

  belongs_to :sailing, optional: true
  belongs_to :passenger, optional: true
  has_many :ledger_entries, dependent: :destroy

  validates :reference, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :schema_version, inclusion: { in: SCHEMA_VERSIONS }
  validate :payload_present

  after_commit :write_ledger_entry, on: [:create, :update]

  def display_payload
    return nil if payload.nil?
    copy = payload.deep_dup
    copy["status"] = status if copy.is_a?(Hash)
    copy
  end

  # Legacy callback recomputes its own integer-cent amount.
  def ledger_amount_cents
    data = payload || {}
    legs = schema_version == 0 ? data.dig("ticket", "legs") : data["segments"]
    base = Array(legs).sum { |leg| schema_version == 0 ? decimal_text_to_cents(leg["fare"]) : leg["fare_cents"].to_i }
    percent = data.dig("discount", "percent").to_i
    base - ((base * percent) / 100)
  end

  private

  def payload_present
    errors.add(:payload, "is required") if payload.nil? && raw_payload.blank?
  end

  def decimal_text_to_cents(value)
    whole, fraction = value.to_s.split(".", 2)
    (whole.to_i * 100) + fraction.to_s.ljust(2, "0")[0, 2].to_i
  end

  def write_ledger_entry
    return unless saved_change_to_status?
    case status
    when "confirmed"
      ledger_entries.create!(kind: "charge", amount_cents: ledger_amount_cents)
    when "cancelled"
      ledger_entries.create!(kind: "refund", amount_cents: -ledger_amount_cents)
    end
  end
end
