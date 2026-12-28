class Passenger < ApplicationRecord
  has_many :bookings
  validates :code, presence: true, uniqueness: true
end
