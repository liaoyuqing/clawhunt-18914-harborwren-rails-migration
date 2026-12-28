class Sailing < ApplicationRecord
  has_many :bookings
  validates :code, presence: true, uniqueness: true
  validates :capacity, numericality: { integer: true, greater_than: 0 }
end
